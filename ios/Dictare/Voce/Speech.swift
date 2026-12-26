import AVFoundation

enum SpeechEvent {
    /// Fragmentul în curs, de la începutul lui; poate fi rescris.
    case partial(String)
    /// Fragmentul încheiat, cu cuvintele de care motorul nu este sigur.
    case final(String, unsure: [String])
    case level(Float)
    case failed(String)
}

/// Un motor pornește o singură dată. Fiecare apăsare pe „Dictează” face unul nou, cu microfon nou,
/// ca nicio stare veche să nu poată bloca dictarea următoare.
@MainActor
protocol SpeechEngine: AnyObject {
    func start(_ onEvent: @escaping @MainActor (SpeechEvent) -> Void) async throws
    /// Încheie fragmentul în curs și eliberează microfonul.
    func stop() async
}

enum SpeechProblem: LocalizedError {
    case noMicrophone, microphoneBusy, noSpeechPermission, unavailable, notReady, interrupted

    var errorDescription: String? {
        switch self {
        case .noMicrophone: "Aplicația nu are voie să folosească microfonul. Permite accesul din Configurări, Aplicații, Dictare."
        case .microphoneBusy: "Microfonul nu poate fi pornit. Încheie apelul sau înregistrarea din altă aplicație și încearcă din nou."
        case .noSpeechPermission: "Aplicația nu are voie să folosească recunoașterea vocală. Permite accesul din Configurări, Aplicații, Dictare."
        case .unavailable: "Recunoașterea vocală Apple în română nu este disponibilă acum. Verifică internetul sau folosește modelul de pe telefon."
        case .notReady: "Modelul vocal nu este pregătit încă."
        case .interrupted: "Microfonul a fost întrerupt. Apasă „Dictează” ca să continui."
        }
    }
}

/// Sursa de sunet: microfonul, sau un fișier în teste. Livrează 16 kHz, mono.
protocol AudioInput: AnyObject {
    func start(onAudio: @escaping @Sendable ([Float]) -> Void, onInterruption: @escaping @Sendable () -> Void) async throws
    func stop()
}

enum Audio {
    static let rate = 16_000
    static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(rate), channels: 1, interleaved: false)!

    static func buffer(_ samples: [Float]) -> AVAudioPCMBuffer {
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(max(samples.count, 1)))!
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            if let base = source.baseAddress { buffer.floatChannelData![0].update(from: base, count: samples.count) }
        }
        return buffer
    }

    static func level(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        let power = samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count)
        return min(1, power.squareRoot() * 8)
    }
}

final class Microphone: AudioInput {
    private let engine = AVAudioEngine()
    private var observers: [NSObjectProtocol] = []
    private var running = false

    func start(onAudio: @escaping @Sendable ([Float]) -> Void, onInterruption: @escaping @Sendable () -> Void) async throws {
        guard await AVAudioApplication.requestRecordPermission() else { throw SpeechProblem.noMicrophone }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.record, mode: .default, options: [.allowBluetoothHFP])
            try session.setActive(true)
        } catch { throw SpeechProblem.microphoneBusy }

        do { try listen(onAudio) } catch {
            release()
            throw SpeechProblem.microphoneBusy
        }
        running = true
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: nil) { note in
                if note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue { onInterruption() }
            },
            center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
                // S-au conectat sau scos căștile: același microfon pornește cu formatul nou.
                guard let self, self.running else { return }
                self.engine.inputNode.removeTap(onBus: 0)
                do { try self.listen(onAudio) } catch { onInterruption() }
            },
            center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: nil) { _ in onInterruption() },
        ]
    }

    func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        guard running else { return }
        running = false
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        release()
    }

    private func listen(_ onAudio: @escaping @Sendable ([Float]) -> Void) throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0, let converter = AVAudioConverter(from: format, to: Audio.format) else {
            throw SpeechProblem.microphoneBusy
        }
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * Double(Audio.rate) / format.sampleRate) + 32
            guard let out = AVAudioPCMBuffer(pcmFormat: Audio.format, frameCapacity: capacity) else { return }
            var given = false
            converter.convert(to: out, error: nil) { _, status in
                status.pointee = given ? .noDataNow : .haveData
                defer { given = true }
                return given ? nil : buffer
            }
            guard out.frameLength > 0 else { return }
            onAudio(Array(UnsafeBufferPointer(start: out.floatChannelData![0], count: Int(out.frameLength))))
        }
        engine.prepare()
        do { try engine.start() } catch {
            input.removeTap(onBus: 0)
            throw error
        }
    }

    private func release() { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
}

import Foundation
import Speech

/// Recunoașterea Apple. Fiecare fragment dintre două pauze este o cerere nouă, încheiată complet
/// înainte de următoarea; sunetul din timpul schimbului se păstrează și intră în cererea nouă.
@MainActor
final class AppleSpeech: SpeechEngine {
    /// Recunoaște în română fără internet doar dacă Apple oferă limba pe telefonul acesta.
    static var worksOffline: Bool { SFSpeechRecognizer(locale: locale)?.supportsOnDeviceRecognition ?? false }
    private static let locale = Locale(identifier: "ro-RO")

    private let input: AudioInput
    private let hints: [String]
    private let recognizer = SFSpeechRecognizer(locale: locale)
    private var onEvent: (@MainActor (SpeechEvent) -> Void)?
    private var audio: AsyncStream<[Float]>.Continuation?
    private var feeder: Task<Void, Never>?
    private var clock: Task<Void, Never>?

    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var generation = 0
    private var heard = ""
    private var began = Date()
    private var changed = Date()
    private var ending: Date?          // cererea curentă așteaptă rezultatul final
    private var held: [[Float]] = []   // sunet primit cât timp cererea se încheie
    private var failures = 0
    private var stopped = false
    private var finished: CheckedContinuation<Void, Never>?

    init(hints: [String], input: AudioInput = Microphone()) {
        self.hints = hints
        self.input = input
    }

    func start(_ onEvent: @escaping @MainActor (SpeechEvent) -> Void) async throws {
        let status = await withCheckedContinuation { done in
            SFSpeechRecognizer.requestAuthorization { done.resume(returning: $0) }
        }
        guard status == .authorized else { throw SpeechProblem.noSpeechPermission }
        guard let recognizer, recognizer.isAvailable else { throw SpeechProblem.unavailable }
        self.onEvent = onEvent
        let (stream, continuation) = AsyncStream<[Float]>.makeStream()
        audio = continuation
        try await input.start(onAudio: { continuation.yield($0) }, onInterruption: {
            Task { @MainActor in onEvent(.failed(SpeechProblem.interrupted.localizedDescription)) }
        })
        open()
        feeder = Task { [weak self] in
            for await samples in stream { self?.take(samples) }
        }
        clock = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                self?.tick()
            }
        }
    }

    func stop() async {
        input.stop()
        audio?.finish()
        await feeder?.value
        stopped = true
        if request != nil {
            if ending == nil { end() }
            await withCheckedContinuation { finished = $0 }
        }
        clock?.cancel()
        onEvent?(.level(0))
        onEvent = nil
    }

    private func open() {
        guard let recognizer else { return }
        generation += 1
        let current = generation
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        request.contextualStrings = hints
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        self.request = request
        heard = ""
        began = .now
        changed = .now
        ending = nil
        task = recognizer.recognitionTask(with: request) { result, error in
            let text = result?.bestTranscription.formattedString
            let final = result?.isFinal ?? false
            let unsure = final ? result!.bestTranscription.segments.filter { $0.confidence > 0 && $0.confidence < 0.4 }.map(\.substring) : []
            let failure = error as NSError?
            Task { @MainActor [weak self] in self?.receive(current, text, final, unsure, failure) }
        }
        let waiting = held
        held = []
        waiting.forEach { request.append(Audio.buffer($0)) }
    }

    private func take(_ samples: [Float]) {
        onEvent?(.level(Audio.level(samples)))
        if let request, ending == nil { request.append(Audio.buffer(samples)) } else { held.append(samples) }
    }

    private func receive(_ from: Int, _ text: String?, _ final: Bool, _ unsure: [String], _ error: NSError?) {
        guard from == generation, request != nil else { return } // răspuns întârziat de la o cerere veche
        if let text, !text.isEmpty {
            failures = 0
            if text != heard {
                heard = text
                changed = .now
                if !final { onEvent?(.partial(text)) }
            }
        }
        if final { close(unsure) }
        else if let error {
            // 1110: în fragment nu s-a auzit vorbire. Nu este o defecțiune.
            if heard.isEmpty, ending == nil, error.code != 1110 { failures += 1 }
            close([])
        }
    }

    private func tick() {
        if let ending {
            if Date().timeIntervalSince(ending) > 2.5 { close([]) }
        } else if request != nil {
            let pause = !heard.isEmpty && Date().timeIntervalSince(changed) > 1.4
            // Apple încheie singur cererile după circa un minut.
            if pause || Date().timeIntervalSince(began) > 50 { end() }
        } else if !stopped, Date().timeIntervalSince(changed) > 0.5 {
            open()
        }
    }

    private func end() {
        ending = .now
        request?.endAudio()
    }

    private func close(_ unsure: [String]) {
        task?.cancel()
        task = nil
        request = nil
        ending = nil
        if !heard.isEmpty { onEvent?(.final(heard, unsure: unsure)) }
        if stopped {
            finished?.resume()
            finished = nil
        } else if failures >= 3 {
            onEvent?(.failed(SpeechProblem.unavailable.localizedDescription))
        } else if failures > 0 {
            changed = .now // tick() deschide cererea următoare după o scurtă pauză
        } else {
            open()
        }
    }
}

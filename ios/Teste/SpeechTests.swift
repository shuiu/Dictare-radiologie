import AVFoundation
@testable import Dictare
import XCTest

/// Trimite un fișier sau mostre în locul microfonului.
private final class Recording: AudioInput {
    let samples: [Float]
    private(set) var stopped = false
    init(_ samples: [Float]) { self.samples = samples }

    convenience init(file: URL) throws {
        let source = try AVAudioFile(forReading: file)
        let all = AVAudioPCMBuffer(pcmFormat: source.processingFormat, frameCapacity: AVAudioFrameCount(source.length))!
        try source.read(into: all)
        precondition(source.processingFormat.sampleRate == Double(Audio.rate))
        self.init(Array(UnsafeBufferPointer(start: all.floatChannelData![0], count: Int(all.frameLength))))
    }

    func start(onAudio: @escaping @Sendable ([Float]) -> Void, onInterruption: @escaping @Sendable () -> Void) async throws {
        for at in stride(from: 0, to: samples.count, by: 1600) { onAudio(Array(samples[at..<min(at + 1600, samples.count)])) }
    }
    func stop() { stopped = true }
}

@MainActor
final class SpeechTests: XCTestCase {
    private func voice(_ seconds: Double) -> [Float] { [Float](repeating: 0.5, count: Int(seconds * Double(Audio.rate))) }
    private func silence(_ seconds: Double) -> [Float] { [Float](repeating: 0, count: Int(seconds * Double(Audio.rate))) }

    /// „Recunoaște” durata vocii, ca să se vadă dacă s-a pierdut sunet.
    private let fake = SpeechModels(
        detector: { { block in block.contains { $0 > 0.1 } ? 1 : 0 } },
        transcribe: { samples in Transcript(text: String(format: "%.1f", Double(samples.filter { $0 > 0.1 }.count) / Double(Audio.rate))) })

    private func dictate(_ input: Recording, _ models: SpeechModels) async throws -> (finals: [String], partials: [String]) {
        var finals: [String] = [], partials: [String] = []
        let speech = LocalSpeech(input: input) { models }
        try await speech.start { event in
            switch event {
            case .final(let t, _): finals.append(t)
            case .partial(let t): partials.append(t)
            case .failed(let m): XCTFail(m)
            case .level: break
            }
        }
        await speech.stop()
        XCTAssertTrue(input.stopped)
        return (finals, partials)
    }

    func testPausesSplitPhrasesAndNothingIsLost() async throws {
        let r = try await dictate(Recording(silence(1) + voice(3) + silence(1.5) + voice(2) + silence(0.2)), fake)
        XCTAssertEqual(r.finals, ["3.0", "2.0"])
        XCTAssertFalse(r.partials.isEmpty)
    }

    func testVeryLongSpeechIsCutWithoutLoss() async throws {
        let r = try await dictate(Recording(voice(60)), fake)
        XCTAssertGreaterThan(r.finals.count, 1)
        XCTAssertEqual(r.finals.compactMap(Double.init).reduce(0, +), 60, accuracy: 0.3)
    }

    func testDictatingAgainAndAgain() async throws {
        for _ in 1...5 {
            let r = try await dictate(Recording(voice(1) + silence(1)), fake)
            XCTAssertEqual(r.finals, ["1.0"])
        }
    }

    func testSpeechBeforeTheModelLoadsIsKept() async throws {
        var finals: [String] = []
        let fake = fake
        let speech = LocalSpeech(input: Recording(voice(2) + silence(1))) {
            try await Task.sleep(for: .milliseconds(400))
            return fake
        }
        try await speech.start { if case .final(let t, _) = $0 { finals.append(t) } }
        await speech.stop()
        XCTAssertEqual(finals, ["2.0"])
    }

    /// Modelul adevărat, pe o înregistrare în română. Rulează numai când CI dă fișierul.
    func testRealModel() async throws {
        guard let path = ProcessInfo.processInfo.environment["INREGISTRARE"] else { throw XCTSkip("fără înregistrare") }
        let models = try await VoiceModel.load()
        for turn in 1...2 {
            let r = try await dictate(Recording(file: URL(filePath: path)), models)
            print("MASURAT dictarea \(turn), provizoriu: \(r.partials)")
            print("MASURAT dictarea \(turn), final: \(r.finals)")
            // Cum ajunge textul în raport, după corectorul de termeni.
            let text = r.finals.map { TextEngine.shared.process($0, autoPunctuation: true).text }.joined(separator: " ").lowercased()
            print("MASURAT dictarea \(turn), în raport: \(text)")
            for word in ["ficat", "rinichi", "chist"] { XCTAssertTrue(text.contains(word), "lipsește „\(word)” din: \(text)") }
            XCTAssertFalse(r.partials.isEmpty)
        }
    }
}

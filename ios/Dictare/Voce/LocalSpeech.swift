import Foundation

struct Transcript: Sendable {
    var text: String
    var unsure: [String] = []
}

/// Cele două modele de care are nevoie recunoașterea de pe telefon.
struct SpeechModels: Sendable {
    static let block = 4096 // 256 ms, mărimea cerută de detectorul de voce
    /// Pornește un detector de voce nou și întoarce, pentru fiecare bloc, probabilitatea de vorbire.
    var detector: @Sendable () -> (@Sendable ([Float]) async throws -> Float)
    var transcribe: @Sendable ([Float]) async throws -> Transcript
}

/// Recunoaștere pe telefon: taie vocea la pauze și rescrie fragmentul curent pe măsură ce vorbești.
@MainActor
final class LocalSpeech: SpeechEngine {
    private let input: AudioInput
    private let models: @Sendable () async throws -> SpeechModels
    private var audio: AsyncStream<[Float]>.Continuation?
    private var worker: Task<Void, Never>?

    /// Înregistrarea pornește imediat; dacă modelul încă se încarcă, sunetul așteaptă și se scrie după aceea.
    init(input: AudioInput = Microphone(), models: @escaping @Sendable () async throws -> SpeechModels) {
        self.models = models
        self.input = input
    }

    func start(_ onEvent: @escaping @MainActor (SpeechEvent) -> Void) async throws {
        let (stream, continuation) = AsyncStream<[Float]>.makeStream()
        audio = continuation
        try await input.start(onAudio: { continuation.yield($0) }, onInterruption: {
            Task { @MainActor in onEvent(.failed(SpeechProblem.interrupted.localizedDescription)) }
        })
        let models = models
        worker = Task.detached(priority: .userInitiated) {
            do {
                var segmenter = Segmenter(models: try await models()) { event in await onEvent(event) }
                for await samples in stream { try await segmenter.add(samples) }
                try await segmenter.finish()
            } catch {
                await onEvent(.failed("Recunoașterea s-a oprit. Textul de până acum este păstrat. \(error.localizedDescription)"))
            }
        }
    }

    func stop() async {
        input.stop()
        audio?.finish()
        await worker?.value
    }
}

struct Segmenter {
    private static let rate = Audio.rate
    private static let preroll = 2 * SpeechModels.block
    private static let long = 12 * rate      // de aici ajunge o pauză scurtă
    private static let longest = 24 * rate   // tăiere forțată

    private let models: SpeechModels
    private let detect: @Sendable ([Float]) async throws -> Float
    private let emit: @Sendable (SpeechEvent) async -> Void
    private var waiting: [Float] = []   // încă netrecut prin detector
    private var segment: [Float] = []   // fragmentul curent; în pauză, ultimele două blocuri
    private var speaking = false
    private var quiet = 0
    private var decodedAt = 0
    private var pace = 0.8              // secunde de sunet între două rescrieri

    init(models: SpeechModels, emit: @escaping @Sendable (SpeechEvent) async -> Void) {
        self.models = models
        self.emit = emit
        detect = models.detector()
    }

    mutating func add(_ samples: [Float]) async throws {
        waiting += samples
        while waiting.count >= SpeechModels.block {
            let block = Array(waiting.prefix(SpeechModels.block))
            waiting.removeFirst(SpeechModels.block)
            try await take(block)
        }
        if speaking, Double(segment.count - decodedAt) >= pace * Double(Self.rate) {
            decodedAt = segment.count
            let began = Date()
            let partial = try await transcribe()
            // Pe un telefon lent rescrie mai rar, ca să nu rămână în urma vocii.
            pace = max(0.8, 3 * Date().timeIntervalSince(began))
            if !partial.text.isEmpty { await emit(.partial(partial.text)) }
        }
    }

    mutating func finish() async throws {
        if !waiting.isEmpty {
            let rest = waiting + [Float](repeating: 0, count: SpeechModels.block - waiting.count)
            waiting = []
            try await take(rest)
        }
        try await close()
        await emit(.level(0))
    }

    private mutating func take(_ block: [Float]) async throws {
        await emit(.level(Audio.level(block)))
        let probability = try await detect(block)
        segment += block
        if speaking {
            quiet = probability < 0.35 ? quiet + 1 : 0
            let pause = segment.count >= Self.long ? 1 : 3
            if quiet >= pause || segment.count >= Self.longest { try await close() }
        } else if probability >= 0.5 {
            speaking = true
            quiet = 0
            decodedAt = 0
        } else {
            segment = Array(segment.suffix(Self.preroll))
        }
    }

    private mutating func close() async throws {
        guard speaking else { return }
        let result = try await transcribe()
        await emit(.final(result.text, unsure: result.unsure))
        speaking = false
        segment = Array(segment.suffix(min(quiet, 2) * SpeechModels.block))
        quiet = 0
        decodedAt = 0
    }

    private func transcribe() async throws -> Transcript {
        // Fragmentele foarte scurte („virgulă”) ies mai bine cu puțină liniște după ele.
        try await models.transcribe(segment + [Float](repeating: 0, count: max(Self.rate / 4, 3 * Self.rate / 2 - segment.count)))
    }
}

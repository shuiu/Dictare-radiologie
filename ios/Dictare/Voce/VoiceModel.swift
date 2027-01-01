import FluidAudio
import Foundation
import Observation

/// Descarcă și ține în memorie modelul de recunoaștere de pe telefon (Parakeet Ultra).
@MainActor @Observable
final class VoiceModel {
    enum State: Equatable {
        case missing, downloading(Double), preparing, ready, failed(String)
    }

    private(set) var state: State = .missing
    private(set) var models: SpeechModels?
    private var task: Task<Void, Never>?

    var needsDownload: Bool { models == nil && !Self.isDownloaded }

    static var isDownloaded: Bool {
        AsrModels.modelsExist(at: AsrModels.defaultCacheDirectory(for: .ultra), version: .ultra)
    }

    func prepareIfDownloaded() {
        if Self.isDownloaded { prepare() }
    }

    func prepare() {
        guard task == nil, models == nil else { return }
        state = Self.isDownloaded ? .preparing : .downloading(0)
        task = Task {
            do {
                models = try await Self.load { progress in
                    Task { @MainActor in self.show(progress) }
                }
                state = .ready
            } catch {
                state = .failed("Modelul nu a putut fi pregătit. Verifică internetul și spațiul liber (cel puțin 1,5 GB), apoi încearcă din nou. \(error.localizedDescription)")
            }
            task = nil
        }
    }

    /// Așteaptă modelul, dacă tocmai se încarcă.
    func ready() async throws -> SpeechModels {
        prepare()
        await task?.value
        if let models { return models }
        throw Failure(message: { if case .failed(let m) = state { m } else { "Modelul vocal nu este pregătit." } }())
    }

    private struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private func show(_ progress: DownloadProgress) {
        guard models == nil, task != nil else { return }
        if case .downloading = progress.phase { state = .downloading(progress.fractionCompleted) } else if Self.isDownloaded { state = .preparing }
    }

    nonisolated static func load(progress: @escaping ProgressHandler = { _ in }) async throws -> SpeechModels {
        let models = try await AsrModels.downloadAndLoad(version: .ultra, progressHandler: progress)
        let vad = try await VadManager()
        // Modelul se poate descărca oricând din nou, deci nu ocupă loc în copia de rezervă.
        var folder = URL.applicationSupportDirectory.appending(path: "FluidAudio", directoryHint: .isDirectory)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)

        let asr = AsrManager(models: models)
        return SpeechModels(
            detector: {
                let state = Detector(vad: vad)
                return { try await state.probability($0) }
            },
            transcribe: { samples in
                var decoder = try TdtDecoderState()
                let result = try await asr.transcribe(samples, decoderState: &decoder, language: .romanian)
                return Transcript(text: result.text, unsure: unsureWords(result.tokenTimings ?? []))
            })
    }

    private actor Detector {
        let vad: VadManager
        var state = VadStreamState.initial()
        init(vad: VadManager) { self.vad = vad }
        func probability(_ block: [Float]) async throws -> Float {
            let result = try await vad.processStreamingChunk(block, state: state)
            state = result.state
            return result.probability
        }
    }

    /// Cuvintele în care cel puțin o bucată a fost aleasă cu încredere mică.
    nonisolated static func unsureWords(_ tokens: [TokenTiming]) -> [String] {
        var words: [(text: String, confidence: Float)] = []
        for t in tokens {
            let piece = t.token.replacingOccurrences(of: "▁", with: " ")
            if piece.hasPrefix(" ") || words.isEmpty { words.append((piece, t.confidence)) }
            else { words[words.count - 1] = (words[words.count - 1].text + piece, min(words[words.count - 1].confidence, t.confidence)) }
        }
        return words.filter { $0.confidence < 0.4 }
            .map { $0.text.trimmingCharacters(in: .whitespaces.union(.punctuationCharacters)) }
            .filter { $0.count > 2 }
    }
}

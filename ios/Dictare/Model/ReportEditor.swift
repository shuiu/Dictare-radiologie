import Observation
import SwiftData
import UIKit

/// Textul deschis: locul în care intră vocea, fragmentul provizoriu, anularea și salvarea.
@MainActor @Observable
final class ReportEditor {
    let report: Report
    private let context: ModelContext
    private let engine: TextEngine

    private(set) var text: String
    private(set) var marks: Marks
    private(set) var flags: [Flag] = []
    /// Fragmentul care încă se poate schimba, în poziții UTF-16 din `text`.
    private(set) var live: NSRange?
    var selection: NSRange
    private(set) var listening = false
    private(set) var working = false
    var level: Float = 0
    var problem: String?

    private var anchor: Int?
    private var phrases: [Phrase] = []
    private var speech: (any SpeechEngine)?
    private var saveTask: Task<Void, Never>?

    private struct Phrase { var before: String; var after: String; var marks: Marks; var anchor: Int }

    init(report: Report, context: ModelContext, engine: TextEngine? = nil) {
        self.report = report
        self.context = context
        self.engine = engine ?? .shared
        text = report.text
        marks = report.marks
        selection = NSRange(location: report.text.length, length: 0)
        rescan()
    }

    /// Textul fără fragmentul provizoriu.
    var settled: String {
        guard let live else { return text }
        return (text as NSString).replacingCharacters(in: live, with: "")
    }
    var canUndo: Bool { live == nil && phrases.last?.after == text }
    var doubts: Int { Set(flags.filter { $0.kind == .doubt }.map { $0.word.lowercased() }).count }

    // MARK: Dictare

    func start(_ make: () throws -> any SpeechEngine) async {
        guard !listening, !working, report.status != .published else { return }
        working = true
        defer { working = false }
        problem = nil
        do {
            let speech = try make()
            anchor = nil
            try await speech.start { [weak self, weak speech] event in
                guard let self, let speech, self.speech == nil || self.speech === speech else { return }
                self.handle(event)
            }
            self.speech = speech
            listening = true
            UIApplication.shared.isIdleTimerDisabled = true
        } catch {
            problem = error.localizedDescription
        }
    }

    func stop() async {
        guard let speech, !working else { return }
        working = true
        await speech.stop()
        if live != nil { put("", final: true) }
        self.speech = nil
        anchor = nil
        listening = false
        working = false
        level = 0
        UIApplication.shared.isIdleTimerDisabled = false
        saveNow()
    }

    func handle(_ event: SpeechEvent) {
        switch event {
        case .partial(let raw):
            put(raw.trimmed.isEmpty ? "" : engine.partial(raw), final: false)
        case .final(let raw, let unsure):
            guard !raw.trimmed.isEmpty else { put("", final: true); return }
            let before = settled, oldMarks = marks, at = live?.location ?? anchor ?? selection.location
            let auto = UserDefaults.standard.object(forKey: "punctAutomat") as? Bool ?? true
            let result = engine.process(raw, autoPunctuation: auto, keep: marks.accepted)
            put(result.text, final: true)
            let words = Set(result.text.split { !$0.isLetter && !$0.isNumber && $0 != "-" }.map(String.init))
            marks.add(unsure: result.unknown + unsure.filter(words.contains), fixes: result.fixes)
            phrases.append(Phrase(before: before, after: text, marks: oldMarks, anchor: at))
            if phrases.count > 50 { phrases.removeFirst() }
            changed()
        case .level(let value):
            level = value
        case .failed(let message):
            problem = message
            Task { await stop() }
        }
    }

    private func put(_ piece: String, final: Bool) {
        let whole = text as NSString
        let target = live ?? anchor.map { NSRange(location: $0, length: 0) } ?? selection
        let joined = engine.join(whole.substring(to: target.location), piece, whole.substring(from: target.upperBound))
        text = whole.replacingCharacters(in: target, with: joined)
        let end = target.location + joined.length
        if selection.location >= target.upperBound {
            selection.location += joined.length - target.length
        } else if selection.upperBound > target.location {
            selection = NSRange(location: end, length: 0)
        }
        live = final ? nil : NSRange(location: target.location, length: joined.length)
        anchor = final ? end : target.location
        rescan()
    }

    func undoPhrase() {
        guard canUndo, let last = phrases.popLast() else { return }
        text = last.before
        marks = last.marks
        selection = NSRange(location: min(last.anchor, text.length), length: 0)
        if listening { anchor = selection.location }
        changed()
    }

    // MARK: Editare cu tastatura

    /// Întreabă înainte de o modificare din tastatură; ține locul vocii la zi.
    func allowEdit(in range: NSRange, with replacement: String) -> Bool {
        let delta = replacement.length - range.length
        if let live {
            if range.upperBound <= live.location {
                self.live?.location += delta
                anchor = live.location + delta
            } else if range.location < live.upperBound {
                return false // fragmentul se rescrie singur; se poate edita imediat ce este definitiv
            }
        } else if let anchor {
            if range.upperBound <= anchor { self.anchor = anchor + delta }
            else if range.location < anchor { self.anchor = range.location + replacement.length }
        }
        return true
    }

    func typed(_ new: String, selection now: NSRange) {
        selection = now
        guard new != text else { return }
        text = new
        // Unele modificări ale sistemului nu trec prin allowEdit.
        if let live, live.upperBound > new.length { self.live = nil }
        if let anchor, anchor > new.length { self.anchor = new.length }
        changed()
    }

    // MARK: Verificare

    func accept(_ flag: Flag) {
        marks.accept([flag.word])
        changed()
    }

    func replace(_ flag: Flag, with word: String) {
        guard !listening, (text as NSString).length >= flag.range.upperBound,
              (text as NSString).substring(with: flag.range) == flag.word else { return }
        var word = word
        if flag.word.first?.isUppercase == true { word = word.prefix(1).uppercased() + word.dropFirst() }
        text = (text as NSString).replacingCharacters(in: flag.range, with: word)
        selection = NSRange(location: flag.range.location + word.length, length: 0)
        changed()
    }

    /// Pune înapoi ce s-a auzit și nu mai corectează cuvântul acesta în raport.
    func restoreHeard(_ flag: Flag) {
        guard let heard = flag.heard else { return }
        marks.accept(heard.split(separator: " ").map(String.init))
        replace(flag, with: heard)
    }

    // MARK: Pași și salvare

    func perform(_ step: (Report, ModelContext) throws -> Void) async {
        if listening { await stop() }
        guard saveNow() else { return }
        do {
            try step(report, context)
            phrases = []
            rescan()
        } catch { problem = error.localizedDescription }
    }

    func detailsChanged() { scheduleSave() }

    private func changed() {
        rescan()
        scheduleSave()
    }

    private func rescan() { flags = engine.flags(in: text, marks: marks) }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            if !Task.isCancelled { self?.saveNow() }
        }
    }

    @discardableResult
    func saveNow() -> Bool {
        saveTask?.cancel()
        guard !report.isDeleted, report.modelContext != nil else { return true }
        if report.status != .published {
            let body = settled
            if report.text != body { report.text = body; report.modified = .now }
            if report.marks != marks { report.marks = marks }
        }
        do {
            if context.hasChanges { try context.save() }
            return true
        } catch {
            problem = "Raportul nu a putut fi salvat. Textul rămâne pe ecran. \(error.localizedDescription)"
            return false
        }
    }
}

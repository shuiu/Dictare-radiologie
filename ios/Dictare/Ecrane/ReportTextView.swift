import SwiftUI
import UIKit

/// Textul raportului, cu fragmentul provizoriu și semnalările colorate. SwiftUI TextEditor nu poate colora pe iOS 17.
struct ReportTextView: UIViewRepresentable {
    let editor: ReportEditor

    func makeCoordinator() -> Coordinator { Coordinator(editor) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.backgroundColor = .clear
        view.textContainerInset = UIEdgeInsets(top: 14, left: 15, bottom: 14, right: 15)
        view.alwaysBounceVertical = true
        view.keyboardDismissMode = .interactive
        view.spellCheckingType = .no
        view.autocorrectionType = .no
        view.accessibilityLabel = "Textul raportului"
        view.accessibilityIdentifier = "text"
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        let c = context.coordinator
        c.updating = true
        defer { c.updating = false }

        let base: [NSAttributedString.Key: Any] = [.font: UIFont.preferredFont(forTextStyle: .body), .foregroundColor: UIColor.label]
        let moved = view.text != editor.text
        if moved { view.text = editor.text }
        let all = NSRange(location: 0, length: view.textStorage.length)
        let review = editor.report.status == .review
        view.textStorage.beginEditing()
        view.textStorage.setAttributes(base, range: all)
        for flag in editor.flags where (review || flag.kind == .doubt || flag.kind == .fixed) && flag.range.upperBound <= all.length {
            view.textStorage.addAttribute(.backgroundColor, value: flag.kind.color, range: flag.range)
        }
        if let live = editor.live, live.upperBound <= all.length {
            view.textStorage.addAttribute(.foregroundColor, value: UIColor(Color.accent), range: live)
            view.textStorage.removeAttribute(.backgroundColor, range: live)
        }
        view.textStorage.endEditing()
        view.typingAttributes = base

        if view.selectedRange != editor.selection, editor.selection.upperBound <= all.length {
            view.selectedRange = editor.selection
            if !editor.listening { view.scrollRangeToVisible(editor.selection) }
        }
        if moved, let live = editor.live { view.scrollRangeToVisible(live) }
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        let editor: ReportEditor
        var updating = false
        init(_ editor: ReportEditor) { self.editor = editor }

        func textView(_ view: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            editor.allowEdit(in: range, with: text)
        }
        func textViewDidChange(_ view: UITextView) { if !updating { editor.typed(view.text, selection: view.selectedRange) } }
        func textViewDidChangeSelection(_ view: UITextView) {
            if !updating, view.text == editor.text { editor.selection = view.selectedRange }
        }
    }
}

extension Flag.Kind {
    var color: UIColor {
        switch self {
        case .doubt: UIColor(named: "Doubt")!
        case .fixed: UIColor(named: "Fixed")!
        case .side: UIColor(named: "Side")!
        case .num: UIColor(named: "Num")!
        case .neg: UIColor(named: "Neg")!
        }
    }
}

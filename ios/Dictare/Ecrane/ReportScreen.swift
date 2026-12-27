import SwiftData
import SwiftUI

struct ReportScreen: View {
    @Bindable var report: Report
    @State private var editor: ReportEditor
    @State private var settingUp = false
    @Environment(VoiceModel.self) private var voice
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var phase

    init(report: Report, context: ModelContext) {
        self.report = report
        _editor = State(initialValue: ReportEditor(report: report, context: context))
    }

    var body: some View {
        VStack(spacing: 0) {
            if report.status == .published { PublishedView(report: report) } else { editing }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { bar }
        .navigationTitle(report.status.title)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $settingUp) { VoiceSetup() }
        .onChange(of: phase) { _, now in
            guard now == .background else { return }
            editor.saveNow()
            if editor.listening { Task { await editor.stop() } }
        }
        .onDisappear {
            Task {
                await editor.stop()
                editor.saveNow()
                if report.isEmpty, report.versions.isEmpty, report.modelContext != nil { try? ReportStore.delete(report, in: context) }
            }
        }
    }

    @ViewBuilder private var editing: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                TextField("Pacient sau cod", text: $report.patient)
                Divider().frame(height: 22)
                TextField("Examinare", text: $report.exam)
            }
            .textInputAutocapitalization(.sentences)
            .autocorrectionDisabled()
            .submitLabel(.done)
            .padding(.horizontal).padding(.vertical, 10)
            .onChange(of: [report.patient, report.exam]) { editor.detailsChanged() }
            Divider()
            if let problem = editor.problem { ProblemRow(text: problem) { editor.problem = nil } }
            ZStack(alignment: .topLeading) {
                ReportTextView(editor: editor)
                if editor.text.isEmpty {
                    Text(editor.listening ? (voice.models == nil ? "Te înregistrez. Textul apare imediat ce modelul este încărcat." : "Vorbește. Textul apare aici.") : "Apasă „Dictează” și vorbește. Spune „virgulă”, „punct”, „linie nouă”, „paragraf nou”.")
                        .foregroundStyle(.secondary).padding(.horizontal, 20).padding(.top, 14).allowsHitTesting(false)
                }
            }
            if report.status == .review {
                Divider()
                ReviewPanel(editor: editor).frame(maxHeight: 300)
            }
        }
    }

    private var bar: some View {
        VStack(spacing: 10) {
            switch report.status {
            case .draft:
                HStack(spacing: 12) {
                    dictate
                    Button("Șterge ultima frază", systemImage: "arrow.uturn.backward") { editor.undoPhrase() }
                        .labelStyle(.iconOnly).buttonStyle(.bordered).controlSize(.large).disabled(!editor.canUndo)
                    Button { step(ReportStore.review) } label: { Text("Verifică").padding(.vertical, 3) }
                        .buttonStyle(.bordered).controlSize(.large)
                        .disabled(editor.settled.trimmed.isEmpty || editor.working)
                }
            case .review:
                HStack(spacing: 12) {
                    Button("Înapoi") { step(ReportStore.backToDraft) }.buttonStyle(.bordered).controlSize(.large)
                    Button { step(ReportStore.publish) } label: {
                        Text(editor.doubts == 0 ? "Publică" : "Publică oricum (\(editor.doubts) \(editor.doubts == 1 ? "nesigur" : "nesigure"))")
                            .fontWeight(.semibold).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .disabled(editor.settled.trimmed.isEmpty)
                }
            case .published:
                HStack(spacing: 12) {
                    Button("Corectează") { step(ReportStore.correct) }.buttonStyle(.bordered).controlSize(.large)
                    ShareLink(item: report.newestFirst.first?.text ?? "") {
                        Label("Trimite sau copiază", systemImage: "square.and.arrow.up").fontWeight(.semibold).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                }
            }
        }
        .padding(.horizontal).padding(.vertical, 10)
        .background(.bar)
    }

    private var dictate: some View {
        Button {
            if editor.listening { Task { await editor.stop() } } else { startDictation() }
        } label: {
            HStack(spacing: 8) {
                if editor.working { ProgressView().tint(.white) }
                else if editor.listening { LevelBars(level: editor.level) }
                else { Image(systemName: "mic.fill") }
                Text(editor.listening ? "Oprește" : "Dictează").fontWeight(.semibold)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent).controlSize(.large)
        .tint(editor.listening ? Color.red : Color.accent)
        .disabled(editor.working)
        .accessibilityIdentifier("dicteaza")
    }

    private func startDictation() {
        hideKeyboard()
        if voice.needsDownload { settingUp = true; return }
        let voice = voice
        Task { await editor.start { LocalSpeech { try await voice.ready() } } }
    }

    private func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func step(_ f: @escaping (Report, ModelContext) throws -> Void) {
        hideKeyboard()
        Task { await editor.perform(f) }
    }
}

struct ProblemRow: View {
    let text: String
    let close: () -> Void

    var body: some View {
        HStack(alignment: .top) {
            Label(text, systemImage: "exclamationmark.triangle.fill").font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
            Button("Închide", systemImage: "xmark", action: close).labelStyle(.iconOnly)
        }
        .padding(12)
        .background(Color.doubt)
    }
}

private struct LevelBars: View {
    let level: Float

    private func barHeight(_ weight: CGFloat) -> CGFloat { 5 + 15 * CGFloat(level).squareRoot() * weight }

    var body: some View {
        HStack(spacing: 3) {
            ForEach([0.5, 1, 0.7] as [CGFloat], id: \.self) { (weight: CGFloat) in
                Capsule().frame(width: 3, height: barHeight(weight))
            }
        }
        .frame(height: 20)
        .animation(.easeOut(duration: 0.15), value: level)
        .accessibilityHidden(true)
    }
}

private struct PublishedView: View {
    let report: Report

    var body: some View {
        List {
            if let current = report.newestFirst.first {
                Section {
                    Text(current.text).textSelection(.enabled)
                } header: {
                    Text([current.patient, current.exam].filter { !$0.trimmed.isEmpty }.joined(separator: ", ")).textCase(nil)
                } footer: { Text(caption(current)) }
            }
            ForEach(report.newestFirst.dropFirst()) { old in
                DisclosureGroup(caption(old)) { Text(old.text).textSelection(.enabled) }
            }
        }
    }

    private func caption(_ v: ReportVersion) -> String {
        "Versiunea \(v.number), publicată \(v.published.formatted(date: .abbreviated, time: .shortened))"
    }
}

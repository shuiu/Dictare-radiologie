import SwiftData
import SwiftUI

struct ReportList: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Report.modified, order: .reverse) private var reports: [Report]
    @AppStorage("modelOferit") private var offered = false
    @State private var search = ""
    @State private var path: [Report] = []
    @State private var settings = false
    @State private var settingUp = false
    @Environment(VoiceModel.self) private var voice
    @State private var deleting: Report?
    @State private var problem: String?

    private var found: [Report] {
        let q = search.trimmed
        return q.isEmpty ? reports : reports.filter { "\($0.patient) \($0.exam) \($0.text)".localizedStandardContains(q) }
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                ForEach(found) { report in
                    NavigationLink(value: report) { ReportRow(report: report) }
                        .swipeActions {
                            if report.versions.isEmpty { Button("Șterge", role: .destructive) { deleting = report } }
                        }
                }
            }
            .overlay {
                if reports.isEmpty {
                    ContentUnavailableView("Niciun raport", systemImage: "waveform", description: Text("Apasă „Raport nou” și dictează. Rapoartele rămân numai pe acest telefon."))
                } else if found.isEmpty {
                    ContentUnavailableView.search(text: search)
                }
            }
            .navigationTitle("Rapoarte")
            .searchable(text: $search, prompt: "Pacient, examinare, text")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Setări", systemImage: "gearshape") { settings = true }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button { create() } label: {
                    Label("Raport nou", systemImage: "plus").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .padding(.horizontal).padding(.bottom, 8)
            }
            .navigationDestination(for: Report.self) { ReportScreen(report: $0, context: context) }
            .sheet(isPresented: $settings) { SettingsScreen() }
            .sheet(isPresented: $settingUp) { VoiceSetup() }
            .onAppear {
                if voice.needsDownload, !offered { settingUp = true }
                offered = true
            }
            .confirmationDialog("Ștergi ciorna?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible, presenting: deleting) { report in
                Button("Șterge ciorna", role: .destructive) { attempt { try ReportStore.delete(report, in: context) } }
            } message: { _ in Text("Textul ei nu mai poate fi recuperat.") }
            .alert("Nu a reușit", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {} message: { Text(problem ?? "") }
        }
    }

    private func create() {
        attempt {
            let report = Report()
            context.insert(report)
            try context.save()
            path = [report]
        }
    }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { problem = error.localizedDescription }
    }
}

private struct ReportRow: View {
    let report: Report

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(report.title).font(.headline).lineLimit(1)
            if !report.exam.trimmed.isEmpty, report.exam != report.title { Text(report.exam).font(.subheadline).lineLimit(1) }
            Text("\(report.status.title), \(report.modified.formatted(date: .abbreviated, time: .shortened))")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

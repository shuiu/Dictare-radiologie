import SwiftUI

struct ReviewPanel: View {
    let editor: ReportEditor

    private func unique(_ kind: Flag.Kind) -> [Flag] {
        var seen = Set<String>()
        return editor.flags.filter { $0.kind == kind && seen.insert($0.word.lowercased()).inserted }
    }

    var body: some View {
        List {
            let doubts = unique(.doubt), fixed = unique(.fixed)
            if !doubts.isEmpty {
                Section("Cuvinte nesigure") {
                    ForEach(doubts) { flag in
                        row(flag, note: flag.suggestion.map { "Poate ai spus „\($0)”." } ?? "Recunoaștere nesigură sau cuvânt necunoscut.") {
                            if let word = flag.suggestion { Button("Pune „\(word)”") { editor.replace(flag, with: word) } }
                        }
                    }
                }
            }
            if !fixed.isEmpty {
                Section("Corectate automat") {
                    ForEach(fixed) { flag in
                        row(flag, note: "S-a auzit „\(flag.heard ?? "")”.") {
                            Button("Pune ce s-a auzit") { editor.restoreHeard(flag) }
                        }
                    }
                }
            }
            chips("Lateralitate", .side)
            chips("Măsurători și niveluri", .num)
            chips("Negații și sensuri opuse", .neg)
            Section {
                Text(editor.flags.isEmpty ? "Nimic semnalat. Citește raportul o dată și publică-l."
                     : "Semnalările nu prind orice greșeală. Citește tot raportul înainte de publicare.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .listStyle(.insetGrouped)
    }

    private func row(_ flag: Flag, note: String, @ViewBuilder other: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { editor.selection = flag.range } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(flag.word).font(.headline).foregroundStyle(.primary)
                    Text(note).font(.footnote).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            HStack {
                Button("E corect") { editor.accept(flag) }
                other()
            }
            .buttonStyle(.bordered).font(.subheadline)
        }
    }

    @ViewBuilder private func chips(_ title: String, _ kind: Flag.Kind) -> some View {
        let flags = editor.flags.filter { $0.kind == kind }
        if !flags.isEmpty {
            Section(title) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(flags) { flag in
                            Button(flag.word) { editor.selection = flag.range }
                                .buttonStyle(.plain)
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .background(Color(uiColor: kind.color), in: .rect(cornerRadius: 8))
                        }
                    }
                }
            }
        }
    }
}

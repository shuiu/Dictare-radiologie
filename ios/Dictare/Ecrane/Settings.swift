import SwiftUI

struct SettingsScreen: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("punctAutomat") private var autoPunctuation = true
    @State private var terms = TextEngine.ownTerms

    var body: some View {
        NavigationStack {
            Form {
                Section("Recunoașterea vocală") { VoiceStatus() }
                Section {
                    Toggle("Punct automat la pauze", isOn: $autoPunctuation)
                } footer: { Text("Păstrează punctul pus de recunoaștere la sfârșitul unei fraze. Fără el, punctul apare doar când îl dictezi.") }
                Section {
                    TextEditor(text: $terms).frame(minHeight: 140).autocorrectionDisabled().textInputAutocapitalization(.never)
                } header: { Text("Termenii mei") } footer: {
                    Text("Câte un termen pe linie. Ce se aude foarte apropiat este înlocuit cu termenul tău și marcat pentru verificare.")
                }
                Section("Licențe") {
                    Text("Recunoaștere pe telefon: Parakeet Ultra (moondream), pornind de la NVIDIA Parakeet TDT 0.6B v3, CC BY 4.0, conversie Core ML FluidInference. FluidAudio, Apache 2.0. Silero VAD, MIT. Dicționar: filtru construit din dicționarul Hunspell pentru română, © Rospell Team, GPL 2.0 / LGPL 2.1 / MPL 1.1.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Setări").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Gata") { dismiss() } } }
            .onDisappear { if terms != TextEngine.ownTerms { TextEngine.ownTerms = terms } }
        }
    }
}

/// Apare la prima pornire și la „Dictează” cât timp modelul nu este descărcat.
struct VoiceSetup: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(VoiceModel.self) private var voice

    var body: some View {
        NavigationStack {
            Form {
                Section { VoiceStatus() } footer: {
                    Text("Recunoașterea în română se face în aplicație, cu un model propriu. Vocea nu pleacă de pe telefon. După descărcare merge și fără internet.")
                }
            }
            .navigationTitle("Modelul vocal").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(voice.models == nil ? "Mai târziu" : "Gata") { dismiss() } } }
        }
    }
}

private struct VoiceStatus: View {
    @Environment(VoiceModel.self) private var voice

    var body: some View {
        switch voice.state {
        case .missing:
            Button("Descarcă modelul (650 MB)") { voice.prepare() }
        case .downloading(let part):
            VStack(alignment: .leading) {
                ProgressView(value: part) { Text("Se descarcă: \(Int(part * 100))%") }
                Text("Ține aplicația deschisă. Dacă se întrerupe, continuă de unde a rămas.").font(.footnote).foregroundStyle(.secondary)
            }
        case .preparing:
            HStack { ProgressView(); Text("Se pregătește. Prima dată poate dura câteva minute.").padding(.leading, 6) }
        case .ready:
            Label("Gata de dictat", systemImage: "checkmark.circle.fill")
        case .failed(let message):
            Text(message).font(.subheadline)
            Button("Încearcă din nou") { voice.prepare() }
        }
    }
}

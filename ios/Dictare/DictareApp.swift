import SwiftData
import SwiftUI

@main
struct DictareApp: App {
    private let store: Result<ModelContainer, Error>
    @State private var voice = VoiceModel()

    init() {
        store = Result { try ReportStore.container(inMemory: ProcessInfo.processInfo.arguments.contains("-memorie")) }
    }

    var body: some Scene {
        WindowGroup {
            switch store {
            case .success(let container):
                ReportList()
                    .modelContainer(container)
                    .environment(voice)
                    .tint(.accent)
                    .task { await voice.prepareIfDownloaded() }
            case .failure(let error):
                // Nu ștergem niciodată baza de date ca să „reparăm” pornirea.
                ContentUnavailableView("Rapoartele nu pot fi deschise", systemImage: "externaldrive.badge.exclamationmark",
                                       description: Text("Nu am șters nimic. Repornește telefonul și încearcă din nou.\n\n\(error.localizedDescription)"))
            }
        }
    }
}

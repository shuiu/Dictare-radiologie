import Foundation
import SwiftData

enum ReportStatus: String, Codable {
    case draft, review, published

    var title: String {
        switch self {
        case .draft: "Ciornă"
        case .review: "De verificat"
        case .published: "Publicat"
        }
    }
}

/// O corectură făcută automat: ce s-a auzit și ce s-a scris.
struct Fix: Codable, Hashable {
    var heard: String
    var to: String
}

/// Ce trebuie arătat la verificare.
struct Marks: Codable, Equatable {
    var unsure: [String] = []
    var fixes: [Fix] = []
    var accepted: [String] = []

    mutating func add(unsure words: [String], fixes new: [Fix]) {
        for w in words where !unsure.contains(w) { unsure.append(w) }
        let replaced = Set(new.map { $0.to.lowercased() })
        fixes.removeAll { replaced.contains($0.to.lowercased()) }
        fixes += new
    }

    mutating func accept(_ words: [String]) {
        for w in words.map({ $0.lowercased() }) where !accepted.contains(w) { accepted.append(w) }
    }
}

@Model
final class Report {
    @Attribute(.unique) var id: UUID
    var patient: String
    var exam: String
    var text: String
    var statusRaw: String
    var marksData: Data
    var created: Date
    var modified: Date // nu „updated”: Core Data îl citește drept isUpdated
    @Relationship(deleteRule: .cascade, inverse: \ReportVersion.report) var versions: [ReportVersion]

    init() {
        id = UUID()
        patient = ""
        exam = ""
        text = ""
        statusRaw = ReportStatus.draft.rawValue
        marksData = Data()
        created = .now
        modified = .now
        versions = []
    }

    var status: ReportStatus { ReportStatus(rawValue: statusRaw) ?? .draft }
    var marks: Marks {
        get { (try? JSONDecoder().decode(Marks.self, from: marksData)) ?? Marks() }
        set { marksData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }
    var newestFirst: [ReportVersion] { versions.sorted { $0.number > $1.number } }
    var isEmpty: Bool { text.trimmed.isEmpty && patient.trimmed.isEmpty && exam.trimmed.isEmpty }
    var title: String {
        [patient, exam, String(text.trimmed.prefix(60))].map(\.trimmed).first { !$0.isEmpty } ?? "Raport fără nume"
    }
}

/// O versiune publicată. Nu se modifică: o corectură devine versiune nouă.
@Model
final class ReportVersion {
    private(set) var number: Int
    private(set) var patient: String
    private(set) var exam: String
    private(set) var text: String
    private(set) var published: Date
    var report: Report?

    init(number: Int, of report: Report) {
        self.number = number
        patient = report.patient
        exam = report.exam
        text = report.text
        published = .now
    }
}

enum ReportError: LocalizedError {
    case notReviewed, published

    var errorDescription: String? {
        switch self {
        case .notReviewed: "Raportul trebuie verificat înainte de publicare."
        case .published: "Un raport publicat nu se șterge și nu se modifică. Folosește „Corectează”."
        }
    }
}

/// Pașii prin care trece un raport: ciornă, verificare, publicat.
@MainActor
enum ReportStore {
    static func container(inMemory: Bool) throws -> ModelContainer {
        let schema = Schema([Report.self, ReportVersion.self])
        if inMemory {
            return try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        }
        // Fișierele moștenesc protecția folderului: criptate cât timp telefonul este blocat.
        let folder = URL.applicationSupportDirectory.appending(path: "Rapoarte", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.completeUnlessOpen])
        return try container(at: folder.appending(path: "rapoarte.store"))
    }

    static func container(at url: URL) throws -> ModelContainer {
        let schema = Schema([Report.self, ReportVersion.self])
        return try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none))
    }

    static func review(_ report: Report, in context: ModelContext) throws {
        guard report.status == .draft else { return }
        try move(report, to: .review, in: context)
    }

    static func backToDraft(_ report: Report, in context: ModelContext) throws {
        guard report.status == .review else { return }
        try move(report, to: .draft, in: context)
    }

    static func publish(_ report: Report, in context: ModelContext) throws {
        guard report.status == .review, !report.text.trimmed.isEmpty else { throw ReportError.notReviewed }
        report.versions.append(ReportVersion(number: (report.versions.map(\.number).max() ?? 0) + 1, of: report))
        try move(report, to: .published, in: context)
    }

    /// Redeschide un raport publicat; versiunile vechi rămân neatinse.
    static func correct(_ report: Report, in context: ModelContext) throws {
        guard report.status == .published else { return }
        try move(report, to: .draft, in: context)
    }

    static func delete(_ report: Report, in context: ModelContext) throws {
        guard report.versions.isEmpty else { throw ReportError.published }
        context.delete(report)
        try context.save()
    }

    private static func move(_ report: Report, to status: ReportStatus, in context: ModelContext) throws {
        report.statusRaw = status.rawValue
        report.modified = .now
        do { try context.save() } catch {
            context.rollback()
            throw error
        }
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var length: Int { (self as NSString).length }
}

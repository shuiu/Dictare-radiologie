@testable import Dictare
import SwiftData
import XCTest

@MainActor
final class ReportTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws { container = try ReportStore.container(inMemory: true) }

    private func report(_ text: String = "") -> Report {
        let r = Report()
        r.text = text
        context.insert(r)
        return r
    }
    private func editor(_ text: String = "") -> ReportEditor { ReportEditor(report: report(text), context: context, engine: TextEngine(ownTerms: "")) }

    func testPublishingNeedsReviewAndKeepsVersions() throws {
        let r = report("Ficat normal.")
        XCTAssertThrowsError(try ReportStore.publish(r, in: context))
        try ReportStore.review(r, in: context)
        try ReportStore.publish(r, in: context)
        XCTAssertThrowsError(try ReportStore.delete(r, in: context))
        try ReportStore.correct(r, in: context)
        r.text = "Ficat mărit."
        XCTAssertThrowsError(try ReportStore.publish(r, in: context))
        try ReportStore.review(r, in: context)
        try ReportStore.publish(r, in: context)
        XCTAssertEqual(r.newestFirst.map(\.text), ["Ficat mărit.", "Ficat normal."])
        XCTAssertEqual(r.newestFirst.map(\.number), [2, 1])
    }

    func testReportsSurviveRestart() throws {
        let url = URL.temporaryDirectory.appending(path: "\(UUID()).store")
        do {
            let first = try ReportStore.container(at: url)
            let r = Report()
            r.text = "Ficat normal."
            r.marks = Marks(unsure: ["ficat"])
            first.mainContext.insert(r)
            try ReportStore.review(r, in: first.mainContext)
            try ReportStore.publish(r, in: first.mainContext)
        }
        let second = try ReportStore.container(at: url)
        let saved = try XCTUnwrap(second.mainContext.fetch(FetchDescriptor<Report>()).first)
        XCTAssertEqual(saved.status, .published)
        XCTAssertEqual(saved.versions.first?.text, "Ficat normal.")
        XCTAssertEqual(saved.marks.unsure, ["ficat"])
        XCTAssertEqual(saved.modified.timeIntervalSinceNow, 0, accuracy: 60)
    }

    func testLiveTextIsRewrittenThenSettles() {
        let e = editor()
        e.handle(.partial("ficat"))
        XCTAssertEqual(e.text, "Ficat")
        XCTAssertEqual(e.settled, "")
        e.handle(.partial("ficat normal virgulă fără"))
        XCTAssertEqual(e.text, "Ficat normal, fără")
        e.handle(.final("ficat normal virgulă fără leziuni punct", unsure: []))
        XCTAssertEqual(e.text, "Ficat normal, fără leziuni.")
        XCTAssertNil(e.live)
        e.handle(.final("colecist normal", unsure: ["normal"]))
        XCTAssertEqual(e.text, "Ficat normal, fără leziuni. Colecist normal")
        XCTAssertEqual(e.doubts, 1)
        e.undoPhrase()
        XCTAssertEqual(e.text, "Ficat normal, fără leziuni.")
        XCTAssertEqual(e.doubts, 0)
    }

    func testTypingWhileVoiceContinues() {
        let e = editor()
        e.handle(.final("ficat normal punct", unsure: []))
        e.handle(.partial("splina"))
        XCTAssertFalse(e.allowEdit(in: NSRange(location: 15, length: 1), with: "x"), "fragmentul provizoriu nu se editează")
        XCTAssertTrue(e.allowEdit(in: NSRange(location: 0, length: 5), with: "Pancreas"))
        e.typed("Pancreas" + (e.text as NSString).substring(from: 5), selection: NSRange(location: 8, length: 0))
        e.handle(.final("splina omogenă", unsure: []))
        XCTAssertEqual(e.text, "Pancreas normal. Splina omogenă")
    }

    func testSavedTextNeverHoldsProvisionalWords() {
        let e = editor("Ficat normal.")
        e.handle(.partial("ceva provizoriu"))
        e.saveNow()
        XCTAssertEqual(e.report.text, "Ficat normal.")
    }

    func testRestoringWhatWasHeard() throws {
        let e = editor()
        e.handle(.final("leziuni periventiculare", unsure: []))
        XCTAssertEqual(e.text, "Leziuni periventriculare")
        e.restoreHeard(try XCTUnwrap(e.flags.first { $0.kind == .fixed }))
        XCTAssertEqual(e.text, "Leziuni periventiculare")
        XCTAssertFalse(e.flags.contains { $0.kind == .fixed || $0.kind == .doubt })
    }
}

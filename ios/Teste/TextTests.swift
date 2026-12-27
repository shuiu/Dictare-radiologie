@testable import Dictare
import XCTest

@MainActor
final class TextTests: XCTestCase {
    private let engine = TextEngine(ownTerms: "")
    private func text(_ s: String, auto: Bool = false) -> String { engine.process(s, autoPunctuation: auto).text }

    func testSpokenPunctuation() {
        XCTAssertEqual(text("Ficat normal, virgulă, fără leziuni focale punct."), "Ficat normal, fără leziuni focale.")
        XCTAssertEqual(text("Ficat normal. Linie nouă. colecist fără calculi, punct"), "Ficat normal.\nColecist fără calculi.")
        XCTAssertEqual(text("nodul de 12 virgulă 5 pe 8 milimetri"), "nodul de 12,5/8 mm")
        XCTAssertEqual(text("din punct de vedere imagistic"), "din punct de vedere imagistic")
        XCTAssertEqual(text("Ficat normal."), "Ficat normal")
        XCTAssertEqual(text("Ficat normal.", auto: true), "Ficat normal.")
    }

    func testCorrectsTermsWithoutChangingMeaning() {
        let fixed = engine.process("leziuni de miel linizante periventiculare", autoPunctuation: false)
        XCTAssertEqual(fixed.text, "leziuni demielinizante periventriculare")
        XCTAssertEqual(fixed.fixes.map(\.to), ["demielinizante", "periventriculare"])
        XCTAssertEqual(engine.process("leziune hipedensă", autoPunctuation: false).unknown, ["hipedensă"])
        for s in ["rinichi stâng", "rinichi drept", "fără adenopatii", "structură neomogenă"] { XCTAssertEqual(text(s), s) }
    }

    func testKidneyIsCorrectedAndShown() {
        let r = engine.process("Rinic drept normal", autoPunctuation: false)
        XCTAssertEqual(r.text, "Rinichi drept normal")
        XCTAssertEqual(r.fixes, [Fix(heard: "Rinic", to: "rinichi")])
        XCTAssertEqual(engine.process("rinic drept", autoPunctuation: false, keep: ["rinic"]).text, "rinic drept")
    }

    func testFlagsUseTextPositions() {
        let body = "🫁 Nodul stâng de 12 mm, fără adenopatii"
        let flags = engine.flags(in: body, marks: Marks())
        XCTAssertEqual(flags.map(\.word), ["stâng", "12 mm", "fără"])
        for f in flags { XCTAssertEqual((body as NSString).substring(with: f.range), f.word) }
    }

    func testAcceptedWordIsNoLongerFlagged() {
        var marks = Marks(unsure: ["hipedensă"])
        XCTAssertEqual(engine.flags(in: "leziune hipedensă", marks: marks).count, 1)
        marks.accept(["hipedensă"])
        XCTAssertTrue(engine.flags(in: "leziune hipedensă", marks: marks).isEmpty)
    }

    func testLongPhraseIsProcessedQuickly() {
        let phrase = String(repeating: "leziuni hipedense periventiculare cu priză de contrast și edem perilezonal ", count: 4)
        let start = Date()
        _ = engine.process(phrase, autoPunctuation: true)
        let took = Date().timeIntervalSince(start)
        print("MASURAT corectare frază lungă: \(took) s")
        XCTAssertLessThan(took, 1)
    }
}

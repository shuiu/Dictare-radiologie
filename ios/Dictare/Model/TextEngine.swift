import Foundation
import JavaScriptCore

/// Un loc din text care merită recitit.
struct Flag: Equatable, Identifiable {
    enum Kind: String { case doubt, fixed, side, num, neg }
    var kind: Kind
    var range: NSRange
    var word: String
    var heard: String?
    var suggestion: String?
    var id: String { "\(kind.rawValue)\(range.location)" }
}

struct Processed: Equatable {
    var text: String
    var fixes: [Fix]
    var unknown: [String]
}

/// Regulile de text (comenzi vocale, corectarea termenilor, semnalări) sunt în text.js,
/// același fișier ca în varianta de calculator, rulat aici fără nicio pagină web.
@MainActor
final class TextEngine {
    static let shared = TextEngine()

    private let js: JSContext
    private let baseTerms: [String]
    private static let ownKey = "termeniiMei"

    init(ownTerms: String? = nil) {
        js = JSContext()!
        js.exceptionHandler = { _, error in assertionFailure("text.js: \(error?.toString() ?? "?")") }
        func resource(_ name: String, _ ext: String) -> Data {
            try! Data(contentsOf: Bundle.main.url(forResource: name, withExtension: ext)!)
        }
        js.evaluateScript(String(decoding: resource("text", "js"), as: UTF8.self))
        js.evaluateScript("""
            const ios = {
              setup: (bytes, terms) => Text.setup(bytes, terms),
              terms: list => Text.setTerms(list),
              parse: s => Text.parseTerms(s),
              partial: s => Text.format(s).replace(/\\.$/, ''),
              // Parakeet Ultra scrie des „rinic” în loc de „rinichi”; prea scurt pentru corectorul din text.js.
              process: (s, auto, keep) => {
                const heard = keep.includes('rinic') ? [] : s.match(/(?<!\\p{L})rinic(?!\\p{L})/giu) || [];
                const r = Text.process(heard.length ? s.replace(/(?<!\\p{L})(r)inic(?!\\p{L})/giu, '$1inichi') : s, auto, new Set(keep));
                if (heard.length) r.fixes.push({ heard: heard[0], to: 'rinichi' });
                return r;
              },
              join: (a, p, b) => Text.join(a, p, b),
              scan: (t, words, fixes) => Text.scan(t, words, fixes),
            };
            """)
        baseTerms = js.evaluateScript("ios.parse")!.call(withArguments: [String(decoding: resource("termeni", "txt"), as: UTF8.self)])!.toArray() as? [String] ?? []
        let own = Self.lines(ownTerms ?? Self.ownTerms)
        call("setup", bytes(resource("cuvinte", "bin")), baseTerms + own)
    }

    static var ownTerms: String {
        get { UserDefaults.standard.string(forKey: ownKey) ?? "" }
        set {
            UserDefaults.standard.set(newValue, forKey: ownKey)
            shared.call("terms", shared.baseTerms + lines(newValue))
        }
    }

    /// Text provizoriu: doar comenzile vocale, fără corecturi, ca să fie rapid.
    func partial(_ raw: String) -> String { call("partial", raw)?.toString() ?? raw }

    func process(_ raw: String, autoPunctuation: Bool, keep: [String] = []) -> Processed {
        guard let r = call("process", raw, autoPunctuation, keep)?.toDictionary(), let text = r["text"] as? String else {
            return Processed(text: raw, fixes: [], unknown: []) // textul dictat nu se pierde niciodată
        }
        let fixes = (r["fixes"] as? [[String: String]] ?? []).compactMap { f in
            f["heard"].flatMap { heard in f["to"].map { Fix(heard: heard, to: $0) } }
        }
        return Processed(text: text, fixes: fixes, unknown: r["unknown"] as? [String] ?? [])
    }

    func join(_ before: String, _ piece: String, _ after: String) -> String {
        call("join", before, piece, after)?.toString() ?? piece
    }

    func flags(in text: String, marks: Marks) -> [Flag] {
        let fixes = marks.fixes.map { ["heard": $0.heard, "to": $0.to] }
        let accepted = Set(marks.accepted)
        return (call("scan", text, marks.unsure, fixes)?.toArray() as? [[String: Any]] ?? []).compactMap { f in
            guard let kind = (f["kind"] as? String).flatMap(Flag.Kind.init), let s = f["s"] as? Int, let e = f["e"] as? Int,
                  let word = f["t"] as? String else { return nil }
            if kind == .doubt || kind == .fixed, accepted.contains(word.lowercased()) { return nil }
            return Flag(kind: kind, range: NSRange(location: s, length: e - s), word: word,
                        heard: f["heard"] as? String, suggestion: f["suggest"] as? String)
        }
    }

    @discardableResult
    private func call(_ name: String, _ args: Any...) -> JSValue? {
        return js.evaluateScript("ios.\(name)")?.call(withArguments: args)
    }

    private func bytes(_ data: Data) -> JSValue {
        let copy = UnsafeMutableRawPointer.allocate(byteCount: data.count, alignment: 8)
        data.copyBytes(to: copy.assumingMemoryBound(to: UInt8.self), count: data.count)
        let array = JSObjectMakeTypedArrayWithBytesNoCopy(js.jsGlobalContextRef, kJSTypedArrayTypeUint8Array, copy, data.count,
                                                          { pointer, _ in pointer?.deallocate() }, nil, nil)
        return JSValue(jsValueRef: array, in: js)
    }

    private static func lines(_ s: String) -> [String] {
        s.split(whereSeparator: \.isNewline).map { String($0).trimmed }.filter { !$0.isEmpty }
    }
}

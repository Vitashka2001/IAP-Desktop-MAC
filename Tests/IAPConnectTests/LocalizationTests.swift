import Foundation
import Testing

/// Англійська локалізація: кожен рядок із `String(localized:)` має переклад,
/// а специфікатори формату (%@, %lld, %u, %d) у перекладі ті самі, що в ключі.
@Suite("Локалізація")
struct LocalizationTests {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private static func strings(_ language: String) throws -> [String: String] {
        let url = root.appendingPathComponent("Resources/\(language).lproj/Localizable.strings")
        return try #require(NSDictionary(contentsOf: url) as? [String: String])
    }

    /// Рядки без інтерполяції — їх можна знайти простим пошуком у коді.
    private static func plainSourceKeys() throws -> Set<String> {
        let sources = root.appendingPathComponent("Sources")
        let regex = try NSRegularExpression(pattern: #"String\(localized: "((?:[^"\\]|\\[^(])*)"\)"#)
        var keys = Set<String>()
        let files = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)
        while let file = files?.nextObject() as? URL {
            guard file.pathExtension == "swift" else { continue }
            let text = try String(contentsOf: file, encoding: .utf8)
            for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                let literal = String(text[Range(match.range(at: 1), in: text)!])
                keys.insert(literal.replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "%", with: "%%"))
            }
        }
        return keys
    }

    @Test func everyPlainStringHasEnglishTranslation() throws {
        let english = try Self.strings("en")
        let keys = try Self.plainSourceKeys()
        #expect(keys.count > 100)
        let missing = keys.filter { english[$0] == nil }.sorted()
        #expect(missing.isEmpty, "Немає перекладу: \(missing)")
    }

    @Test func formatSpecifiersMatch() throws {
        let regex = try NSRegularExpression(pattern: "%(lld|u|d|@|lf|%)")
        func specifiers(_ s: String) -> [String] {
            regex.matches(in: s, range: NSRange(s.startIndex..., in: s)).map { String(s[Range($0.range, in: s)!]) }
        }
        let english = try Self.strings("en")
        #expect(english.count > 250)
        for (key, value) in english {
            #expect(specifiers(key) == specifiers(value), "\(key) → \(value)")
            #expect(!value.contains(where: { ("а"..."я").contains($0) || "іїєґ".contains($0) }), "Кирилиця в перекладі: \(value)")
        }
    }

    @Test func ukrainianLocalizationIsDeclared() throws {
        _ = try Self.strings("uk")
    }
}

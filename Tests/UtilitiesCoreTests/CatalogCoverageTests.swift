import XCTest

/// The merged app catalog covers every literal key the app's views, its models and `L(_:)` calls use,
/// in English and Spanish.
final class CatalogCoverageTests: XCTestCase {
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    func testEveryLiteralKeyHasEnglishAndSpanish() throws {
        let catalogURL = root.appendingPathComponent("Apps/PrinterUtilities/Localizable.xcstrings")
        let catalog = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: catalogURL)) as? [String: Any])
        let strings = try XCTUnwrap(catalog["strings"] as? [String: [String: Any]])
        // Units and symbols that read the same in both languages.
        let symbols: Set<String> = ["SN", "mm", "ms", "—", "Wi-Fi / Bluetooth"]
        let calls = "L|Text|Button|Toggle|Picker|Section|Label|TextField|SecureField|LabeledContent|TableColumn|Window|"
            + "CommandMenu|Stepper|GroupBox|row|onOffPicker|levelPicker|numberRow|addressRow|Confirm|reading|progress"
        let pattern = try NSRegularExpression(pattern: "\\b(?:\(calls)|SheetFrame\\(title:)\\(\\s*\"((?:[^\"\\\\]|\\\\.)*)\"")
        // The app's views and the app's models, which moved to a library so tests can drive them.
        let folders = ["Apps/PrinterUtilities", "Sources/PrinterUtilitiesModel"]
        let sources = try folders.flatMap { folder in
            try XCTUnwrap(FileManager.default.enumerator(at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil))
                .compactMap { $0 as? URL }
        }
        var checked = 0
        for url in sources where url.pathExtension == "swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let range = Range(match.range(at: 1), in: text) else { continue }
                let key = String(text[range])
                if key.isEmpty || key.contains("\\(") || symbols.contains(key) { continue }
                checked += 1
                let entry = try XCTUnwrap(strings[key], "\(key) in \(url.lastPathComponent)")
                let localizations = try XCTUnwrap(entry["localizations"] as? [String: [String: [String: String]]], key)
                for language in ["en", "es"] {
                    XCTAssertFalse(localizations[language]?["stringUnit"]?["value"]?.isEmpty ?? true, "\(key) \(language)")
                }
            }
        }
        XCTAssertGreaterThan(checked, 400)
    }
}

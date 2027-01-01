import XCTest
import PrinterKitUI
@testable import PrinterUtilitiesModel

/// Home's titles and questions come from the model as keys, so the source scan in
/// `CatalogCoverageTests` cannot see them: check each one has English and Spanish.
final class HomeCatalogTests: XCTestCase {
    private func catalog() throws -> [String: [String: Any]] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Apps/PrinterUtilities/Localizable.xcstrings")
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        return try XCTUnwrap(root["strings"] as? [String: [String: Any]])
    }

    func testEveryHomeKeyHasEnglishAndSpanish() throws {
        let strings = try catalog()
        let settings = HomeControl.allCases.filter(\.changesSetting)
        XCTAssertFalse(settings.isEmpty)
        for control in settings {
            XCTAssertFalse(control.question.isEmpty, "\(control) has no confirmation question")
        }
        let keys = HomeJob.allCases.map(\.title) + HomeControl.allCases.map(\.title) + settings.map(\.question)
            + settings.map(\.summaryTitle)
            + HomeCharacterSet.all.map(\.id) + AppLanguage.allCases.map(\.title)
        for key in keys {
            let entry = try XCTUnwrap(strings[key], "\(key) is missing from the catalog")
            let localizations = try XCTUnwrap(entry["localizations"] as? [String: [String: [String: String]]], key)
            for language in ["en", "es"] {
                XCTAssertFalse(localizations[language]?["stringUnit"]?["value"]?.isEmpty ?? true, "\(key) \(language)")
            }
        }
    }
}

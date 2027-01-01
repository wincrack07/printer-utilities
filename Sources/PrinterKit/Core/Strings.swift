import Foundation

/// Localized strings of the PrinterKit bundle (English and Spanish).
enum PKStrings {
    static func text(_ key: StaticString, _ value: String.LocalizationValue) -> String {
        String(localized: key, defaultValue: value, bundle: .module)
    }
}

import Foundation

/// Sample receipts, texts and logos bundled with the app. They are original to this project
/// and play the roles of the original tool's samples; `Scripts/make-samples.swift` draws the
/// logos and writes the receipts.
///
/// The Traditional receipts are raw ESC/POS with Big5 text and are sent unchanged.
/// The plain text samples are UTF-8.
public enum POSSamples {
    /// A bundled sample file is missing.
    public struct MissingSample: Error, Equatable { public let name: String }

    /// URL of a bundled sample file.
    public static func url(_ name: String, extension ext: String) -> URL? {
        Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Samples")
            ?? Bundle.module.url(forResource: name, withExtension: ext)
    }

    /// Raw bytes of the bundled `Traditional_{58,76,80}.jsp` for the model.
    public static func traditional(_ model: PrinterModel) throws -> Data {
        guard let url = url(model.traditionalSampleName, extension: "jsp") else {
            throw MissingSample(name: model.traditionalSampleName)
        }
        return try Data(contentsOf: url)
    }

    /// Plain text samples (name, URL): Characters (accented letters and symbols of Spanish,
    /// Portuguese, French and German) and Chinese (Simplified Chinese for GBK output).
    public static var textSamples: [(name: String, url: URL)] {
        ["Characters", "Chinese"].compactMap { name in url(name, extension: "txt").map { (name, $0) } }
    }

    /// Logo samples (name, URL): Logo.bmp (the app's mark, 172 × 172) and Pattern.bmp
    /// (a print-quality test pattern, 384 × 96).
    public static var logoSamples: [(name: String, url: URL)] {
        ["Logo", "Pattern"].compactMap { name in url(name, extension: "bmp").map { (name, $0) } }
    }

    /// Initial content of the edit box, English variant of `ctl 1019`.
    public static let welcomeText = "Welcome to use the impact and thermal printer manufactured by professional POS receipt printer company!\r\n"
}

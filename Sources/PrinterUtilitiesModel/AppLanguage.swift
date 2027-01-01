import Foundation

/// The interface language chosen in Settings.
public enum AppLanguage: String, CaseIterable, Sendable, Identifiable {
  /// Follow macOS.
  case system
  case english = "en"
  case spanish = "es"

  public var id: String { rawValue }

  /// The menu title (catalog key). Each language is named in its own language.
  public var title: String {
    switch self {
    case .system: return "System"
    case .english: return "English"
    case .spanish: return "Español"
    }
  }
}

/// Where the language choice is kept: the app's own `AppleLanguages`, which macOS reads at
/// launch, so the app changes language without touching System Settings.
public struct LanguagePreference {
  /// The choice, kept next to `AppleLanguages` so System can be told apart from a system
  /// list that happens to start with English.
  public static let choiceKey = "AppLanguage"
  /// The key macOS reads at launch.
  public static let languagesKey = "AppleLanguages"

  private let defaults: UserDefaults

  /// `defaults` is the app's own domain (`.standard` in the app).
  public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

  /// The stored choice.
  public var choice: AppLanguage {
    get { defaults.string(forKey: Self.choiceKey).flatMap(AppLanguage.init(rawValue:)) ?? .system }
    nonmutating set {
      if newValue == .system {
        defaults.removeObject(forKey: Self.choiceKey)
        defaults.removeObject(forKey: Self.languagesKey)
      } else {
        defaults.set(newValue.rawValue, forKey: Self.choiceKey)
        defaults.set([newValue.rawValue], forKey: Self.languagesKey)
      }
    }
  }

  /// The localization a launch with `choice` uses: the chosen one, or the first of
  /// `available` that matches the system's languages.
  public static func resolved(_ choice: AppLanguage, system: [String], available: [String]) -> String {
    if choice != .system { return choice.rawValue }
    let localizations = available.filter { $0 != "Base" }
    return Bundle.preferredLocalizations(from: localizations, forPreferences: system).first ?? "en"
  }

  /// Whether the running app shows another language than a launch with `choice` would.
  public static func needsRelaunch(_ choice: AppLanguage, running: String, system: [String], available: [String]) -> Bool {
    resolved(choice, system: system, available: available) != running
  }

  /// The system's language list, without this app's own choice.
  public static var systemLanguages: [String] {
    UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?[languagesKey] as? [String]
      ?? Locale.preferredLanguages
  }
}

import Foundation

/// Returns `en` or `es` depending on `language`. Keeping both strings at the
/// call site (rather than a separate strings table) keeps translations easy
/// to find and update next to the UI that uses them.
func t(_ en: String, _ es: String, _ language: AppLanguage) -> String {
    switch language {
    case .english: return en
    case .spanish: return es
    }
}

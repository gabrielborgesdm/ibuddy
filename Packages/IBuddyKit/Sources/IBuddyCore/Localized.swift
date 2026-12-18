internal import Foundation

/// Resolves a string from Core's String Catalog (`Localizable.xcstrings`).
///
/// All user-facing text in Core goes through this helper so it stays translatable.
func localized(_ key: String.LocalizationValue) -> String {
    String(localized: key, bundle: .module)
}

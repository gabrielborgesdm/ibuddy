internal import Foundation

/// Resolves strings from the design system's String Catalog (`Localizable.xcstrings`).
enum DSString {
    static func resolve(_ key: String.LocalizationValue) -> String {
        String(localized: key, bundle: .module)
    }
}

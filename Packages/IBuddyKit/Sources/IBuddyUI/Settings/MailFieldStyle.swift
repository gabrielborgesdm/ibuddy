internal import SwiftUI

#if os(iOS)
    internal import UIKit
#endif

/// Field modifiers that exist on iOS only, so the package still builds for the Mac.
extension View {
    /// A field for an email address, a user name or a host: no capitals, no corrections, no autofill.
    func plainTextEntry(_ keyboard: PlainKeyboard = .standard) -> some View {
        #if os(iOS)
            textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .textContentType(.none)
                .keyboardType(keyboard.type)
        #else
            autocorrectionDisabled().textContentType(.none)
        #endif
    }

    /// A field for a port.
    func numberEntry() -> some View {
        #if os(iOS)
            keyboardType(.numberPad)
        #else
            self
        #endif
    }

    /// A small title in the middle of the bar.
    func inlineTitle() -> some View {
        #if os(iOS)
            navigationBarTitleDisplayMode(.inline)
        #else
            self
        #endif
    }
}

/// The keyboards the Mail forms use.
enum PlainKeyboard {
    case standard, email, url

    #if os(iOS)
        var type: UIKeyboardType {
            switch self {
            case .standard: .default
            case .email: .emailAddress
            case .url: .URL
            }
        }
    #endif
}

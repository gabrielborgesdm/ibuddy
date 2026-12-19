internal import SwiftUI

/// The **Select Text** row of a message's long-press menu.
///
/// It opens the message's text in a sheet where any part of it can be selected and copied. The screen showing the
/// conversation presents that sheet.
struct SelectTextButton: View {
    let action: () -> Void

    var body: some View {
        Button(DSString.resolve("message.selectText"), systemImage: "selection.pin.in.out", action: action)
            .accessibilityIdentifier("message.selectText")
    }
}

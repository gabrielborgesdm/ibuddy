import IBuddyTestSupport
import SwiftUI
import Testing

@testable import IBuddyDesignSystem

/// A card's title and its section headers are headings, so VoiceOver's headings rotor stops on them.
///
/// The accessibility tree of a SwiftUI view can't be read in a test, so this checks the traits the views apply.
/// A person still checks the rotor on a device.
@Suite("Card headings")
struct CardHeadingTests {
    @Test(.spec("design-system/card-titles-are-headings"))
    func titleAndSectionHeadersAreHeadings() {
        #expect(IBCard<EmptyView>.titleTraits.contains(.isHeader), "The card's title")
        #expect(IBCardSectionHeader.traits.contains(.isHeader), "Each day heading")
    }
}

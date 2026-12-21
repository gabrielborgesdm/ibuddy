import Foundation
import SnapshotTesting
import SwiftUI
import Testing

@testable import IBuddyDesignSystem

#if canImport(AppKit)
    import AppKit
#elseif canImport(UIKit)
    import UIKit
#endif

/// Whether these tests run on a Mac in CI.
///
/// Mac snapshots depend on the Mac that recorded them (OS version, screen scale, colour profile), so CI skips them
/// and checks the iOS ones in the Simulator instead. GitHub sets `CI`; tests inside the Simulator don't see it.
#if os(macOS)
    let isMacInCI = ProcessInfo.processInfo.environment["CI"] != nil
#else
    let isMacInCI = false
#endif

/// The ways a component is snapshotted.
struct Appearance: Sendable, CustomTestStringConvertible {
    let name: String
    let colorScheme: ColorScheme
    let textSize: DynamicTypeSize

    var testDescription: String { name }

    static let light = Self(name: "light", colorScheme: .light, textSize: .large)
    static let dark = Self(name: "dark", colorScheme: .dark, textSize: .large)
    static let lightLargest = Self(name: "light-ax3", colorScheme: .light, textSize: .accessibility3)
    static let darkLargest = Self(name: "dark-ax3", colorScheme: .dark, textSize: .accessibility3)

    #if os(iOS)
        /// Light and dark, at the default and the largest accessibility text size.
        static let all: [Self] = [.light, .dark, .lightLargest, .darkLargest]
    #else
        /// Light and dark.
        ///
        /// Text on macOS doesn't follow Dynamic Type, so the accessibility sizes are iOS-only.
        static let all: [Self] = [.light, .dark]
    #endif
}

/// Added to snapshot names on iOS, so the iOS and macOS references sit side by side instead of replacing each other.
#if os(iOS)
    let platformSuffix = "-ios"
#else
    let platformSuffix = ""
#endif

/// What a snapshot of `content` looks at: a phone-width screen with the system background behind it.
@MainActor
private func screen(_ content: some View, in appearance: Appearance, width: CGFloat) -> some View {
    content
        .padding(Spacing.l)
        .frame(width: width, alignment: .topLeading)
        .background(Color.primary.opacity(0.0).background(.background))
        .environment(\.colorScheme, appearance.colorScheme)
        .dynamicTypeSize(appearance.textSize)
}

#if canImport(AppKit)
    @MainActor
    private func hosted(_ content: some View, in appearance: Appearance, width: CGFloat) -> NSView {
        let host = NSHostingView(rootView: screen(content, in: appearance, width: width))
        host.appearance = NSAppearance(named: appearance.colorScheme == .dark ? .darkAqua : .aqua)
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        return host
    }
#elseif canImport(UIKit)
    @MainActor
    private func hosted(_ content: some View, in appearance: Appearance, width: CGFloat) -> UIView {
        let controller = UIHostingController(rootView: screen(content, in: appearance, width: width))
        controller.view.overrideUserInterfaceStyle = appearance.colorScheme == .dark ? .dark : .light
        let size = controller.sizeThatFits(in: CGSize(width: width, height: CGFloat.greatestFiniteMagnitude))
        controller.view.frame = CGRect(origin: .zero, size: size)
        controller.view.layoutIfNeeded()
        return controller.view
    }
#endif

/// Records or checks the snapshot of `content` in each of `appearances`.
@MainActor
func assertSnapshots(
    of content: @autoclosure () -> some View, named name: String, in appearances: [Appearance] = Appearance.all,
    width: CGFloat = 390, fileID: StaticString = #fileID, file: StaticString = #filePath,
    testName: String = #function, line: UInt = #line, column: UInt = #column
) {
    // Tests that check behaviour and take snapshots, such as the dictation ones, keep their checks on CI.
    guard !isMacInCI else { return }
    for appearance in appearances {
        assertSnapshot(
            of: hosted(content(), in: appearance, width: width),
            as: .image(precision: 0.99, perceptualPrecision: 0.97),
            named: "\(name)-\(appearance.name)\(platformSuffix)",
            fileID: fileID, file: file, testName: testName, line: line, column: column)
    }
}

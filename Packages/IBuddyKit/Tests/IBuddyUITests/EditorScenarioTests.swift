import IBuddyCore
import SnapshotTesting
import SwiftUI
import Testing

@testable import IBuddyUI

/// The full-height Markdown editor pushed from a confirmation, and the Changes it leads to.
@Suite("Markdown editor page")
@MainActor
struct EditorScenarioTests {
    private static let twoHundredLines = (1...200).map { "- [ ] Task number \($0) with a few more words to wrap" }
        .joined(separator: "\n")

    #if os(iOS)
        /// Windows the tests made, kept for the life of the test run.
        ///
        /// UIKit tears a window with a navigation bar down inside a Core Animation commit, and a window freed there
        /// crashed the test process, so the windows are kept for the whole run and never freed. Hiding one tears its views down, which crashed too.
        private static var retained: [UIWindow] = []

        /// The editor page in a window that is on screen and key, so its navigation bar, with Done, is drawn.
        private func editorWindow(scheme: ColorScheme, size: DynamicTypeSize) -> UIWindow {
            let screen = NavigationStack {
                MarkdownEditorPage(text: .constant(Self.twoHundredLines), label: "Text to add")
            }
            .environment(\.colorScheme, scheme)
            .dynamicTypeSize(size)
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
            window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
            window.rootViewController = UIHostingController(rootView: screen)
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
            // Let the navigation bar and the toolbar settle in the window.
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
            window.layoutIfNeeded()
            Self.retained.append(window)
            return window
        }

        /// The first navigation bar under `view`, if the page has one.
        private func navigationBar(in view: UIView) -> UINavigationBar? {
            if let bar = view as? UINavigationBar { return bar }
            for subview in view.subviews {
                if let bar = navigationBar(in: subview) { return bar }
            }
            return nil
        }

        // Dynamic Type only applies on iOS. Record on the pinned simulator: run once, review the images, run again.
        @Test(
            "200 lines fill the screen with Done as the one button, at the default and the largest text size",
            .spec("design-system/long-text-at-the-largest-size"),
            arguments: [
                ("default", DynamicTypeSize.large), ("ax5", DynamicTypeSize.accessibility5),
            ])
        func editor(name: String, size: DynamicTypeSize) {
            for (variant, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
                let window = editorWindow(scheme: scheme, size: size)
                #expect(window.isKeyWindow, "It is drawn in a key window, like the real page")
                assertSnapshot(
                    of: window, as: .image(precision: 0.98, perceptualPrecision: 0.95),
                    named: "editor-200-lines-\(name)-\(variant)-ios", testName: "editor")
                // The bar is on screen with room for its title and Done, which the snapshot shows.
                #expect((navigationBar(in: window)?.frame.height ?? 0) > 0, "The page has a navigation bar")
                // Take the page out of the window, so SwiftUI stops updating a hierarchy nothing owns any more.
                window.rootViewController = nil
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
            }
        }
    #endif

    @Test(
        "the Changes are made again from the edited text when the user comes back from the editor",
        .spec("design-system/long-text-at-the-largest-size"))
    func changesAreRecomputedAfterEditing() async {
        let preview = ConfirmationForm.LivePreview { values in
            let text = values["text"] ?? ""
            return [ChangeLine(.removed, "- [ ] Unimed - 14"), ChangeLine(.added, text)]
        }
        let model = ConfirmationFormModel(
            form: ConfirmationForm(
                fields: [
                    .init(
                        key: "text", label: "Text to add", kind: .markdown, value: "- [ ] Unimed - 14", isRequired: true
                    )
                ], livePreview: preview),
            changes: [ChangeLine(.added, "- [ ] Unimed - 14")])

        model.set("text", "- [x] Unimed - 14")
        #expect(model.changes == [ChangeLine(.added, "- [ ] Unimed - 14")], "Nothing changes while typing")
        await model.recomputeChanges()

        #expect(model.changes == [ChangeLine(.removed, "- [ ] Unimed - 14"), ChangeLine(.added, "- [x] Unimed - 14")])
    }
}

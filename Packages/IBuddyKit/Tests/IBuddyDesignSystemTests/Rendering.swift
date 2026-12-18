import SwiftUI

#if canImport(AppKit)
    import AppKit
#elseif canImport(UIKit)
    import UIKit
#endif

/// Puts `view` in a real window, so it lays out and starts whatever work it would start on screen.
///
/// Keep the returned object alive while the view is in use.
@MainActor
final class RenderedView {
    #if canImport(AppKit)
        let window: NSWindow
        let host: NSHostingView<AnyView>

        init(_ view: some View, width: CGFloat = 320) {
            host = NSHostingView(rootView: AnyView(view.frame(width: width)))
            window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: width, height: 600), styleMask: [.titled], backing: .buffered,
                defer: false)
            window.contentView = host
            window.orderBack(nil)
            host.layoutSubtreeIfNeeded()
        }
    #elseif canImport(UIKit)
        let window: UIWindow
        let controller: UIHostingController<AnyView>

        init(_ view: some View, width: CGFloat = 320) {
            controller = UIHostingController(rootView: AnyView(view.frame(width: width)))
            window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 600))
            window.rootViewController = controller
            window.makeKeyAndVisible()
            controller.view.layoutIfNeeded()
        }
    #endif
}

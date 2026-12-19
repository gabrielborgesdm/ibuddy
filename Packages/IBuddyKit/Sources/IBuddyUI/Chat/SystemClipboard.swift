internal import Foundation

#if canImport(UIKit)
    internal import UIKit
    internal import UniformTypeIdentifiers
#elseif canImport(AppKit)
    internal import AppKit
#endif

/// The system clipboard.
public struct SystemClipboard: ClipboardWriting {
    /// Creates the writer.
    public init() {}

    @MainActor
    public func write(markdown: String, plain: String) {
        #if canImport(UIKit)
            UIPasteboard.general.setItems(
                [["net.daringfireball.markdown": markdown, UTType.utf8PlainText.identifier: plain]])
        #elseif canImport(AppKit)
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(plain, forType: .string)
            pasteboard.setString(markdown, forType: NSPasteboard.PasteboardType("net.daringfireball.markdown"))
        #endif
    }
}

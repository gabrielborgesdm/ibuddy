internal import Foundation

/// What kinds of file a vault holds, by extension.
enum VaultFiles {
    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "gif", "webp"]
    static let officeExtensions: Set<String> = ["docx", "pptx", "xlsx", "doc", "ppt", "xls", "rtf", "txt"]

    static func fileExtension(_ path: String) -> String { (path as NSString).pathExtension.lowercased() }
    static func isNote(_ path: String) -> Bool { fileExtension(path) == "md" }
    static func isPDF(_ path: String) -> Bool { fileExtension(path) == "pdf" }
    static func isImage(_ path: String) -> Bool { imageExtensions.contains(fileExtension(path)) }
    static func isOffice(_ path: String) -> Bool { officeExtensions.contains(fileExtension(path)) }

    /// Whether the vault indexes a file at `path`: a note, a PDF, an Office file or an image.
    static func isIndexed(_ path: String) -> Bool {
        isNote(path) || isPDF(path) || isImage(path) || isOffice(path)
    }

    /// Whether `path` is inside a folder or a file Obsidian or the system keeps for itself: `.obsidian/`,
    /// `.trash/`, and anything whose name starts with a dot.
    static func isHidden(_ path: String) -> Bool {
        path.split(separator: "/").contains { $0.hasPrefix(".") }
    }

    /// `path` the way it is compared: composed Unicode, as people type it.
    static func canonical(_ path: String) -> String { path.precomposedStringWithCanonicalMapping }
}

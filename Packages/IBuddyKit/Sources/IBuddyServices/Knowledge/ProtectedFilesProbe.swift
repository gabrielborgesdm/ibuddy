public import Foundation
internal import os

/// Whether the index's files can be read: false only before the first unlock after a restart.
///
/// The index is protected until the first unlock (`completeUntilFirstUserAuthentication`), so it stays readable
/// while the phone is locked, which is when background indexing runs. `UIApplication.isProtectedDataAvailable`
/// answers a different question (the stricter `complete` class), and read at launch it can be false before the
/// app is active, so this reads a small file with the index's protection instead.
///
/// Only a protection error makes it false. Any other failure (a full disk, a missing folder) is logged, privately,
/// and counted as available: the index then reports the real error when it is opened.
public struct ProtectedFilesProbe: Sendable {
    private let file: URL
    private let logger = Logger(subsystem: "dev.ibuddy", category: "protected-files")

    /// Creates the probe, whose file lives in the index's folder under `directory`.
    public init(directory: URL) {
        file = directory.appending(path: "knowledge").appending(path: ".protection-probe")
    }

    /// Whether files protected until the first unlock can be read now.
    public var isAvailable: Bool {
        do {
            _ = try Data(contentsOf: file)
            return true
        } catch {
            if Self.isProtection(error) { return false }
            if !Self.isMissing(error) {
                logger.error("The protection probe couldn't be read: \(error.localizedDescription, privacy: .private)")
                return true
            }
        }
        do {
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("ok".utf8).write(
                to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return true
        } catch {
            if Self.isProtection(error) { return false }
            logger.error("The protection probe couldn't be written: \(error.localizedDescription, privacy: .private)")
            return true
        }
    }

    /// Whether `error` says the file is protected and can't be opened yet: a permission error from Cocoa or POSIX, at
    /// the top or underneath.
    static func isProtection(_ error: any Error) -> Bool {
        let nsError = error as NSError
        switch (nsError.domain, nsError.code) {
        case (NSCocoaErrorDomain, NSFileReadNoPermissionError), (NSCocoaErrorDomain, NSFileWriteNoPermissionError),
            (NSPOSIXErrorDomain, Int(EPERM)), (NSPOSIXErrorDomain, Int(EACCES)):
            return true
        default:
            if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError { return isProtection(underlying) }
            return false
        }
    }

    /// Whether `error` says there is no such file.
    static func isMissing(_ error: any Error) -> Bool {
        let nsError = error as NSError
        switch (nsError.domain, nsError.code) {
        case (NSCocoaErrorDomain, NSFileReadNoSuchFileError), (NSCocoaErrorDomain, NSFileNoSuchFileError),
            (NSPOSIXErrorDomain, Int(ENOENT)):
            return true
        default:
            if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError { return isMissing(underlying) }
            return false
        }
    }
}

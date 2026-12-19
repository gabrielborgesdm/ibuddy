import Foundation
import IBuddyTestSupport
import SwiftUI
import Testing

@testable import IBuddyDesignSystem

@Suite("Design tokens")
struct TokenTests {
    @Test("spacing grows in the documented steps")
    func spacing() {
        #expect([Spacing.xs, Spacing.s, Spacing.m, Spacing.l, Spacing.xl] == [4, 8, 12, 16, 24])
    }

    @Test("radii are defined for cards, bubbles and chips")
    func radii() {
        #expect(Radius.card > Radius.chip)
        #expect(Radius.bubble > Radius.chip)
    }

    @Test("Reduce Motion turns every motion token into no animation")
    func reduceMotionRemovesAnimation() {
        for motion in [Motion.standard, .quick, .emphasized] {
            #expect(motion.animation(reduceMotion: true) == nil, "\(motion) moves nothing")
            #expect(motion.animation(reduceMotion: false) != nil)
        }
    }

    /// Every animation goes through `ibAnimation`, which drops the movement when Reduce Motion is on.
    ///
    /// The chat moves nothing on its own, so this is what keeps it still. A raw animation would ignore the setting.
    @Test(.spec("design-system/reduce-motion"))
    func everyAnimationRespectsReduceMotion() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let folders = ["App", "Shared", "Widgets", "Packages/IBuddyKit/Sources", "Packages/IBuddyPlugins/Sources"]
        let rawAnimation = /withAnimation|\.animation\(|\.transition\(/
        // A call that hands the setting over, such as `Motion.standard.animation(reduceMotion: reduceMotion)`, is
        // fine. Anything else, such as a literal `true` or `false`, isn't the setting.
        let passesTheSetting = /reduceMotion: reduceMotion\b/
        var offenders: [String] = []
        for folder in folders {
            let url = root.appending(path: folder)
            guard let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil) else { continue }
            for case let file as URL in files
            where file.pathExtension == "swift" && file.lastPathComponent != "Tokens.swift" {
                let lines = try String(contentsOf: file, encoding: .utf8)
                    .split(separator: "\n", omittingEmptySubsequences: false)
                for (index, line) in lines.enumerated()
                where line.contains(rawAnimation) && !line.contains(passesTheSetting) {
                    offenders.append("\(folder)/\(file.lastPathComponent):\(index + 1)")
                }
            }
        }
        #expect(FileManager.default.fileExists(atPath: root.appending(path: "App").path), "The scan found the sources")
        #expect(offenders.isEmpty, "Use ibAnimation instead: \(offenders)")
    }

    @Test("reduce transparency makes surfaces opaque")
    func reduceTransparencyChoosesOpaque() {
        #expect(SurfaceStyle.resolve(reduceTransparency: true) == .opaque)
        #expect(SurfaceStyle.resolve(reduceTransparency: false) == .glass)
    }
}

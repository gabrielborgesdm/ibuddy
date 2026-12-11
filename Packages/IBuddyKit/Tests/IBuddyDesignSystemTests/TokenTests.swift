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

    @Test(.spec("design-system/reduce-motion"))
    func reduceMotionRemovesAnimation() {
        for motion in [Motion.standard, .quick, .emphasized] {
            #expect(motion.animation(reduceMotion: true) == nil, "\(motion) moves nothing")
            #expect(motion.animation(reduceMotion: false) != nil)
        }
    }

    @Test("reduce transparency makes surfaces opaque")
    func reduceTransparencyChoosesOpaque() {
        #expect(SurfaceStyle.resolve(reduceTransparency: true) == .opaque)
        #expect(SurfaceStyle.resolve(reduceTransparency: false) == .glass)
    }
}

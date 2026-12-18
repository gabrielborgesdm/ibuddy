public import SwiftUI

/// The distances between things.
///
/// Feature code uses these instead of literal paddings.
public enum Spacing {
    /// 4 pt.
    public static let xs: CGFloat = 4
    /// 8 pt.
    public static let s: CGFloat = 8  // swiftlint:disable:this identifier_name
    /// 12 pt.
    public static let m: CGFloat = 12  // swiftlint:disable:this identifier_name
    /// 16 pt.
    public static let l: CGFloat = 16  // swiftlint:disable:this identifier_name
    /// 24 pt.
    public static let xl: CGFloat = 24
}

/// Corner radii.
public enum Radius {
    /// Cards and sheets.
    public static let card: CGFloat = 16
    /// Message bubbles.
    public static let bubble: CGFloat = 18
    /// Small chips and badges.
    public static let chip: CGFloat = 12
}

/// The colors that are specific to IBuddy.
///
/// Everything else uses the system's semantic colors.
public enum IBColor {
    /// The one brand tint.
    public static let brandTint = Color(red: 0.05, green: 0.52, blue: 0.60)
}

/// How long and how springy animations are, and what happens when Reduce Motion is on.
public enum Motion: Sendable, Hashable {
    /// Ordinary transitions.
    case standard
    /// Small, immediate feedback.
    case quick
    /// Something that should be noticed, such as a card appearing.
    case emphasized

    /// The animation to use, or `nil` when Reduce Motion is on, so the change happens without movement.
    public func animation(reduceMotion: Bool) -> Animation? {
        guard !reduceMotion else { return nil }
        switch self {
        case .standard: return .smooth(duration: 0.3)
        case .quick: return .smooth(duration: 0.15)
        case .emphasized: return .spring(duration: 0.5, bounce: 0.2)
        }
    }
}

extension View {
    /// Animates changes of `value` with `motion`, unless Reduce Motion is on.
    public func ibAnimation(_ motion: Motion, value: some Equatable) -> some View {
        modifier(MotionModifier(motion: motion, value: value))
    }
}

private struct MotionModifier<Value: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let motion: Motion
    let value: Value

    func body(content: Content) -> some View {
        content.animation(motion.animation(reduceMotion: reduceMotion), value: value)
    }
}

/// Whether a surface is translucent glass or an opaque fill.
public enum SurfaceStyle: Sendable, Hashable {
    /// Liquid Glass.
    case glass
    /// An opaque system background, used when Reduce Transparency is on.
    case opaque

    /// The style to use for the given accessibility setting.
    public static func resolve(reduceTransparency: Bool) -> Self {
        reduceTransparency ? .opaque : .glass
    }
}

extension EnvironmentValues {
    /// Forces the composer's surface to be opaque, even when Reduce Transparency is off.
    ///
    /// For tests and previews, which can't change the system setting.
    @Entry var ibForceOpaqueSurfaces = false
}

extension View {
    /// Draws `shape` behind the view as glass, or as an opaque fill when Reduce Transparency is on.
    public func ibSurface(in shape: some Shape) -> some View {
        modifier(SurfaceModifier(shape: AnyShape(shape)))
    }
}

private struct SurfaceModifier: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.ibForceOpaqueSurfaces) private var forceOpaque
    let shape: AnyShape

    func body(content: Content) -> some View {
        switch SurfaceStyle.resolve(reduceTransparency: reduceTransparency || forceOpaque) {
        case .glass: content.glassEffect(.regular, in: shape)
        case .opaque: content.background(Color.secondary.opacity(0.12), in: shape)
        }
    }
}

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
    /// The symbol that marks a problem: a warning sign, never text, which stays in the primary color.
    public static let warning = Color.orange
    /// An opaque fill a step off the page color, never glass: it stands out from a grouped list's background in light
    /// and dark, and from the rows inside it.
    ///
    /// Increase Contrast makes it stronger.
    public static func surface(_ contrast: ColorSchemeContrast) -> Color {
        Color.secondary.opacity(contrast == .increased ? 0.24 : 0.12)
    }
    /// The fill behind a line a change adds, for the given appearance.
    ///
    /// Primary text on it keeps 4.5:1 or more.
    ///
    /// A function of the color scheme, because the design system draws colors with SwiftUI alone: read
    /// `@Environment(\.colorScheme)` and pass it.
    public static func diffAdded(_ scheme: ColorScheme) -> Color { DiffPalette.color(.added, scheme) }
    /// The fill behind a line a change removes, for the given appearance.
    ///
    /// Primary text on it keeps 4.5:1 or more.
    public static func diffRemoved(_ scheme: ColorScheme) -> Color { DiffPalette.color(.removed, scheme) }
}

/// The two tints of a before/after preview, as numbers so their contrast can be checked.
enum DiffPalette {
    enum Kind { case added, removed }

    /// The red, green and blue of a tint, 0 to 1.
    struct RGB: Equatable {
        let red: Double, green: Double, blue: Double
    }

    static func rgb(_ kind: Kind, dark: Bool) -> RGB {
        switch (kind, dark) {
        case (.added, false): RGB(red: 0.80, green: 0.93, blue: 0.80)
        case (.added, true): RGB(red: 0.10, green: 0.30, blue: 0.14)
        case (.removed, false): RGB(red: 1.00, green: 0.82, blue: 0.82)
        case (.removed, true): RGB(red: 0.42, green: 0.13, blue: 0.13)
        }
    }

    /// The tint for an appearance.
    static func color(_ kind: Kind, _ scheme: ColorScheme) -> Color {
        let value = rgb(kind, dark: scheme == .dark)
        return Color(red: value.red, green: value.green, blue: value.blue)
    }

    /// The WCAG contrast ratio of black or white text on `tint`.
    static func contrast(of tint: RGB, withWhiteText white: Bool) -> Double {
        func linear(_ value: Double) -> Double {
            value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(tint.red) + 0.7152 * linear(tint.green) + 0.0722 * linear(tint.blue)
        let text = white ? 1.0 : 0.0
        let (lighter, darker) = (max(luminance, text), min(luminance, text))
        return (lighter + 0.05) / (darker + 0.05)
    }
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
    @Environment(\.colorSchemeContrast) private var contrast
    let shape: AnyShape

    func body(content: Content) -> some View {
        switch SurfaceStyle.resolve(reduceTransparency: reduceTransparency || forceOpaque) {
        case .glass: content.glassEffect(.regular, in: shape)
        case .opaque: content.background(IBColor.surface(contrast), in: shape)
        }
    }
}

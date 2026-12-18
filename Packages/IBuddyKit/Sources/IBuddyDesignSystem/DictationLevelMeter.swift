public import SwiftUI

/// Shows that the microphone hears the person: seven bars that follow the voice.
///
/// With Reduce Motion on it is a still waveform symbol.
public struct DictationLevelMeter: View {
    private let level: Float
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let profile: [CGFloat] = [0.45, 0.7, 0.9, 1, 0.9, 0.7, 0.45]
    private static let minimumHeight: CGFloat = 4
    private static let maximumHeight: CGFloat = 22

    /// Creates the meter.
    ///
    /// - Parameter level: The loudness from 0 to 1.
    public init(level: Float) {
        self.level = level
    }

    /// The heights of the bars for a level, from the first bar to the last.
    static func barHeights(level: Float) -> [CGFloat] {
        let clamped = CGFloat(min(max(level, 0), 1))
        return profile.map { minimumHeight + (maximumHeight - minimumHeight) * clamped * $0 }
    }

    /// How the meter looks.
    enum Style: Equatable {
        /// Bars that follow the voice.
        case bars
        /// A still waveform symbol.
        case still

        static func resolve(reduceMotion: Bool) -> Self { reduceMotion ? .still : .bars }
    }

    public var body: some View {
        Group {
            if Style.resolve(reduceMotion: reduceMotion) == .still {
                Image(systemName: "waveform").foregroundStyle(IBColor.brandTint)
            } else {
                HStack(spacing: 3) {
                    ForEach(Array(Self.barHeights(level: level).enumerated()), id: \.offset) { _, height in
                        Capsule().fill(IBColor.brandTint).frame(width: 3, height: height)
                    }
                }
                .frame(height: Self.maximumHeight)
                .ibAnimation(.quick, value: level)
            }
        }
        .accessibilityHidden(true)
        .accessibilityIdentifier("composer.levelMeter")
    }
}

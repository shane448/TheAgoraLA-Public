import SwiftUI

enum AgoraTheme {
    static let background = LinearGradient(
        gradient: Gradient(colors: [parchment, sand, cloud]),
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let orbGradient = RadialGradient(
        gradient: Gradient(colors: [bronze.opacity(0.45), .clear]),
        center: .center,
        startRadius: 10,
        endRadius: 150
    )

    static let waveGradient = LinearGradient(
        gradient: Gradient(colors: [lapis.opacity(0.18), .clear]),
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let cardGradient = LinearGradient(
        gradient: Gradient(colors: [cardSurface, cardSurface.opacity(0.92)]),
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    /// White text on this gradient meets WCAG AA contrast (4.5:1) from end to end.
    static let accentGradient = LinearGradient(
        gradient: Gradient(colors: [bronzeDeep, terracotta]),
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    /// The Now Playing surface switches to this while Complete Hands-Free is on,
    /// so a glance tells you the player is listening rather than waiting on taps.
    static let handsFreeAccentGradient = LinearGradient(
        gradient: Gradient(colors: [lapis, lapisDeep]),
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let cardStroke = Color.white.opacity(0.6)
    static let cardSurface = Color(red: 0.99, green: 0.98, blue: 0.96)
    static let tagBackground = Color.white.opacity(0.7)

    static let ink = obsidian
    static let inkMuted = obsidianMuted
    static let inkOnAccent = Color.white
    static let accent = bronze
    /// Bronze dark enough for text and small icons on parchment and cards (about 5:1).
    static let accentText = bronzeText
    static let destructive = terracotta
    /// Terracotta dark enough for small warning text on parchment and cards (about 5.8:1).
    static let destructiveText = terracottaText
    static let handsFreeAccent = lapis
    /// The Backlog's yellow, on its home button and on Archive. Pair it with `ink`: white
    /// on yellow is too faint to read, and `ink` is about 9:1.
    static let archive = Color(red: 0.97, green: 0.79, blue: 0.25)
    static let progressTrack = obsidian.opacity(0.20)
    static let shadow = Color.black.opacity(0.15)

    // Each font scales with Dynamic Type along the curve of the matching system style,
    // so large titles grow gently and small print stays readable.
    static let titleFont = headerTitleFont(size: 30)
    static func headerTitleFont(size: CGFloat) -> Font { .custom("IowanOldStyle-Bold", size: size, relativeTo: .largeTitle) }
    static let subtitleFont = Font.custom("IowanOldStyle-Italic", size: 16, relativeTo: .subheadline)
    static let cardTitleFont = Font.custom("AvenirNext-DemiBold", size: 16, relativeTo: .headline)
    static let cardValueFont = Font.custom("AvenirNext-DemiBold", size: 22, relativeTo: .title2)
    static let bodyFont = Font.custom("AvenirNext-Regular", size: 16, relativeTo: .body)
    static let buttonFont = Font.custom("AvenirNext-DemiBold", size: 14, relativeTo: .subheadline)
    static let largeButtonFont = Font.custom("AvenirNext-DemiBold", size: 18, relativeTo: .headline)
    /// Helper text, disclosures and instructions: smaller than body, still comfortable to read.
    static let footnoteFont = Font.custom("AvenirNext-Regular", size: 13, relativeTo: .footnote)
    /// Short uppercase labels and badges only; use footnoteFont for sentences.
    static let tagFont = Font.custom("AvenirNext-Medium", size: 11, relativeTo: .caption2)

    struct PrimaryButtonStyle: ButtonStyle {
        @Environment(\.isEnabled) private var isEnabled

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .font(AgoraTheme.buttonFont)
                .foregroundStyle(AgoraTheme.inkOnAccent)
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .frame(minHeight: 44)
                .background(
                    Capsule().fill(AgoraTheme.accentGradient)
                )
                .contentShape(Capsule())
                .saturation(isEnabled ? 1 : 0)
                .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1.0) : 0.45)
                .animation(.easeOut(duration: 0.15), value: isEnabled)
        }
    }

    private static let parchment = Color(red: 0.98, green: 0.96, blue: 0.92)
    private static let sand = Color(red: 0.94, green: 0.91, blue: 0.86)
    private static let cloud = Color(red: 0.97, green: 0.97, blue: 0.98)
    private static let obsidian = Color(red: 0.15, green: 0.16, blue: 0.18)
    private static let obsidianMuted = Color(red: 0.33, green: 0.34, blue: 0.36)
    private static let bronze = Color(red: 0.77, green: 0.55, blue: 0.24)
    private static let bronzeDeep = Color(red: 0.62, green: 0.40, blue: 0.14)
    private static let bronzeText = Color(red: 0.55, green: 0.36, blue: 0.12)
    private static let terracotta = Color(red: 0.74, green: 0.33, blue: 0.23)
    private static let terracottaText = Color(red: 0.64, green: 0.25, blue: 0.17)
    // Built like the bronze/terracotta pair: saturation held steady and the hue
    // swept, rather than one hue darkened, so the blue catches light the way the
    // orange does instead of reading as a solid slab.
    private static let lapis = Color(red: 0.17, green: 0.40, blue: 0.58)
    private static let lapisDeep = Color(red: 0.17, green: 0.24, blue: 0.55)
}

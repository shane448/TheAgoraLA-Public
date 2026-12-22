import SwiftUI

extension View {
    /// Offers to retry a failed library save. Apply it on every screen that edits
    /// episodes (including sheets), because an alert can't present from a view
    /// that is already presenting a sheet.
    func episodeSaveErrorAlert(_ episodeStore: EpisodeStore, isSuppressed: Bool = false) -> some View {
        alert("Changes Need Saving", isPresented: Binding(
            get: { episodeStore.saveError != nil && !isSuppressed },
            set: { if !$0 { episodeStore.saveError = nil } }
        )) {
            Button("Retry Save") { episodeStore.retrySaving() }
            Button("Keep Editing", role: .cancel) { }
        } message: {
            Text(episodeStore.saveError ?? "Please retry saving your changes.")
        }
    }

    func aiProcessingConsent(
        isPresented: Binding<Bool>,
        allowTitle: String = "Allow AI & Analyze",
        onAllow: @escaping () -> Void,
        onCancel: @escaping () -> Void = {}
    ) -> some View {
        alert("Allow AI Processing?", isPresented: isPresented) {
            Button(allowTitle, action: onAllow)
            Button("Not Now", role: .cancel, action: onCancel)
        } message: {
            Text(AIProcessingConsent.disclosure)
        }
    }
}

#if os(iOS) || os(tvOS) || os(visionOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

enum AgoraCardStyle {
    /// A standalone card that floats above the background.
    case raised
    /// A row in a long list: a lighter shadow keeps scrolling smooth and the list calm.
    case row
}

struct AgoraCard<Content: View>: View {
    let style: AgoraCardStyle
    let content: Content

    init(style: AgoraCardStyle = .raised, @ViewBuilder content: () -> Content) {
        self.style = style
        self.content = content()
    }

    var body: some View {
        content
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: style == .row ? 18 : 22, style: .continuous)
                    .fill(AgoraTheme.cardGradient)
                    .overlay(
                        RoundedRectangle(cornerRadius: style == .row ? 18 : 22, style: .continuous)
                            .strokeBorder(AgoraTheme.cardStroke, lineWidth: 1)
                    )
                    .shadow(
                        color: style == .row ? AgoraTheme.shadow.opacity(0.5) : AgoraTheme.shadow,
                        radius: style == .row ? 6 : 18,
                        x: 0,
                        y: style == .row ? 3 : 10
                    )
            )
    }
}

struct AgoraPillButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(AgoraTheme.buttonFont)
            .foregroundStyle(AgoraTheme.inkOnAccent)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .frame(minHeight: 44)
            .background(
                Capsule()
                    .fill(AgoraTheme.accentGradient)
                    .shadow(color: AgoraTheme.shadow, radius: isEnabled ? 8 : 0, x: 0, y: 4)
            )
            .contentShape(Capsule())
            .saturation(isEnabled ? 1 : 0)
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1.0) : 0.45)
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.15), value: isEnabled)
    }
}

/// The one main action on an Easy Mode screen: full width and hard to miss.
struct AgoraLargeButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(AgoraTheme.largeButtonFont)
            .foregroundStyle(AgoraTheme.inkOnAccent)
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(Capsule().fill(AgoraTheme.accentGradient))
            .contentShape(Capsule())
            .saturation(isEnabled ? 1 : 0)
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1.0) : 0.4)
            .animation(.easeOut(duration: 0.15), value: isEnabled)
    }
}

struct AgoraOutlineButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var role: ButtonRole?

    func makeBody(configuration: Configuration) -> some View {
        let tint = role == .destructive ? AgoraTheme.destructiveText : AgoraTheme.ink
        configuration.label
            .font(AgoraTheme.buttonFont)
            .foregroundStyle(tint)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .frame(minHeight: 44)
            .background(
                Capsule()
                    .fill(AgoraTheme.cardSurface)
                    .overlay(
                        Capsule().strokeBorder(
                            role == .destructive ? AgoraTheme.destructive.opacity(0.45) : AgoraTheme.ink.opacity(0.16),
                            lineWidth: 1
                        )
                    )
            )
            .contentShape(Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1.0) : 0.45)
            .animation(.easeOut(duration: 0.15), value: isEnabled)
    }
}

/// Short, consistent haptic cues. Safe to call from any main-actor UI code.
@MainActor
enum AgoraHaptics {
    static func success() {
        #if os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #endif
    }

    static func warning() {
        #if os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        #endif
    }

    static func error() {
        #if os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.error)
        #endif
    }

    static func selection() {
        #if os(iOS)
        UISelectionFeedbackGenerator().selectionChanged()
        #endif
    }

    static func impact() {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
    }
}

extension View {
    /// `onChange` that uses the iOS 17 two-value form when available, so the app
    /// stays warning-free on newer SDKs while keeping iOS 16 support.
    @ViewBuilder
    func onValueChange<Value: Equatable>(of value: Value, perform action: @escaping (Value) -> Void) -> some View {
        if #available(iOS 17.0, macOS 14.0, *) {
            onChange(of: value) { _, newValue in action(newValue) }
        } else {
            onChange(of: value, perform: action)
        }
    }

    /// A 44-point minimum tap area for small text buttons, per Apple's HIG.
    func agoraMinimumTapTarget() -> some View {
        frame(minHeight: 44).contentShape(Rectangle())
    }
}

struct AgoraTag: View {
    let text: String
    /// Off for text whose letter case carries meaning, such as "501(c)(3)".
    var uppercased = true

    var body: some View {
        Text(uppercased ? text.uppercased() : text)
            .font(AgoraTheme.tagFont)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .foregroundStyle(AgoraTheme.ink)
            .background(
                Capsule().fill(AgoraTheme.tagBackground)
            )
    }
}

struct AgoraExpandableText: View {
    let text: String
    var collapsedLineLimit = 6
    var expansionThreshold = 280
    var font = AgoraTheme.bodyFont
    var color = AgoraTheme.inkMuted

    @State private var isExpanded = false

    private var needsExpansion: Bool {
        text.count > expansionThreshold
            || text.split(separator: "\n", omittingEmptySubsequences: false).count > collapsedLineLimit
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text)
                .font(font)
                .foregroundStyle(color)
                .lineLimit(isExpanded ? nil : collapsedLineLimit)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            if needsExpansion {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        isExpanded.toggle()
                    }
                } label: {
                    Label(
                        isExpanded ? "Show less" : "Show more",
                        systemImage: isExpanded ? "chevron.up" : "chevron.down"
                    )
                    .font(AgoraTheme.footnoteFont.weight(.semibold))
                    .foregroundStyle(AgoraTheme.accentText)
                    .agoraMinimumTapTarget()
                }
                .buttonStyle(.plain)
                .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
                .accessibilityHint(isExpanded ? "Collapses this text" : "Expands the full text")
            }
        }
        .onValueChange(of: text) { _ in
            isExpanded = false
        }
    }
}

struct AgoraBackgroundView: View {
    // Looked up once per launch rather than on every redraw. Any of these asset
    // names, if added to the catalog later, becomes the background artwork.
    private static let coverImage: Image? = {
        let candidates = ["AppLogo", "AppCover", "Logo", "Cover", "Brand", "BrandLogo"]
        #if os(iOS) || os(tvOS) || os(visionOS)
        for name in candidates {
            if let uiImage = UIImage(named: name) { return Image(uiImage: uiImage) }
        }
        #elseif os(macOS)
        for name in candidates {
            if let nsImage = NSImage(named: name) { return Image(nsImage: nsImage) }
        }
        #endif
        return nil
    }()

    var body: some View {
        ZStack {
            if let image = Self.coverImage {
                GeometryReader { proxy in
                    image
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                        .ignoresSafeArea()
                        .overlay(
                            LinearGradient(
                                gradient: Gradient(colors: [Color.black.opacity(0.20), Color.clear]),
                                startPoint: .top,
                                endPoint: .center
                            )
                        )
                }
            } else {
                fallbackBackground
            }
        }
        .accessibilityHidden(true)
    }

    private var fallbackBackground: some View {
        ZStack {
            AgoraTheme.background
                .ignoresSafeArea()

            Circle()
                .fill(AgoraTheme.orbGradient)
                .frame(width: 320, height: 320)
                .blur(radius: 50)
                .offset(x: 140, y: -160)

            RoundedRectangle(cornerRadius: 80, style: .continuous)
                .fill(AgoraTheme.waveGradient)
                .frame(width: 320, height: 180)
                .blur(radius: 50)
                .rotationEffect(.degrees(-20))
                .offset(x: -160, y: 240)
        }
    }
}

extension View {
    func agoraFieldStyle() -> some View {
        self
            .font(AgoraTheme.bodyFont)
            .foregroundStyle(AgoraTheme.ink)
            .tint(AgoraTheme.accentText)
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.white.opacity(0.85))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(AgoraTheme.ink.opacity(0.12), lineWidth: 1)
            )
    }
}

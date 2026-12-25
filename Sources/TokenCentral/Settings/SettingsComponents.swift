import AppKit
import CoreImage.CIFilterBuiltins
import QuartzCore
import SwiftUI

enum AppAppearance: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

/// Resolves the machine's current light/dark mode independently of SwiftUI's view-scoped
/// `preferredColorScheme` override. TokenCentral never assigns `NSApp.appearance`, so the application-level
/// effective appearance still follows the system appearance while a settings preview is forced.
enum SystemAppearanceResolver {
    static var currentProfileName: String {
        profileName(for: NSApplication.shared.effectiveAppearance)
    }

    static func profileName(for appearance: NSAppearance) -> String {
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? "Dark" : "Light"
    }
}

enum TokenCentralSettingsTheme {
    // Landing-page palette.
    static let brightGreen = Color(red: 74.0 / 255.0, green: 195.0 / 255.0, blue: 17.0 / 255.0)
    static let limeCream = Color(red: 220.0 / 255.0, green: 247.0 / 255.0, blue: 99.0 / 255.0)
    static let whiteSmoke = Color(red: 241.0 / 255.0, green: 242.0 / 255.0, blue: 238.0 / 255.0)
    static let ironGrey = Color(red: 67.0 / 255.0, green: 80.0 / 255.0, blue: 88.0 / 255.0)
    static let greyOlive = Color(red: 132.0 / 255.0, green: 140.0 / 255.0, blue: 142.0 / 255.0)
    static let deepBlack = Color(red: 8.0 / 255.0, green: 9.0 / 255.0, blue: 9.0 / 255.0)
    static let surfaceBlack = Color(red: 13.0 / 255.0, green: 15.0 / 255.0, blue: 16.0 / 255.0)

    static let accent = limeCream
    static let accentSecondary = ironGrey

    static func tuningValue(_ key: String, default defaultValue: CGFloat) -> CGFloat {
        guard UserDefaults.standard.object(forKey: key) != nil else { return defaultValue }
        return CGFloat(UserDefaults.standard.double(forKey: key))
    }

    static func migrateGlassProfilesIfNeeded() {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: "settingsGlassLightCanvasOpacityMigrated") == nil else { return }
        if let stored = defaults.object(forKey: "settingsGlassCanvasOpacityLight") as? Double,
           abs(stored - 0.93) < 0.001 {
            defaults.set(0.18, forKey: "settingsGlassCanvasOpacityLight")
        }
        if let live = defaults.object(forKey: "settingsGlassCanvasOpacity") as? Double,
           abs(live - 0.93) < 0.001 {
            defaults.set(0.18, forKey: "settingsGlassCanvasOpacity")
        }
        defaults.set(true, forKey: "settingsGlassLightCanvasOpacityMigrated")
    }

    static var glassTint: Color { adaptive(
        light: NSColor.black.withAlphaComponent(0.16 * tuningValue("settingsGlassTintStrength", default: 1)),
        dark: NSColor.black.withAlphaComponent(0.32 * tuningValue("settingsGlassTintStrength", default: 1))
    ) }

    private static func adaptive(
        light: NSColor,
        dark: NSColor,
        transparencyAlpha: CGFloat = 1
    ) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let color = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            guard UserDefaults.standard.bool(forKey: "settingsTransparencyEnabled") else {
                return color
            }
            return color.withAlphaComponent(color.alphaComponent * transparencyAlpha)
        })
    }

    static var canvas: Color { adaptive(
        light: NSColor(red: 247.0 / 255.0, green: 247.0 / 255.0, blue: 247.0 / 255.0, alpha: 1),
        dark: NSColor(red: 8.0 / 255.0, green: 9.0 / 255.0, blue: 9.0 / 255.0, alpha: 1),
        transparencyAlpha: tuningValue("settingsGlassCanvasOpacity", default: 0.28)
    ) }

    // AGENTS: Opaque windowShell RGB must match opaque sidebar RGB. The rounded panel corners reveal this chrome; a mismatch is the sidebar divider.
    static var windowShell: Color { adaptive(
        light: NSColor(red: 213.0 / 255.0, green: 214.0 / 255.0, blue: 208.0 / 255.0, alpha: 1),
        dark: NSColor(red: 4.0 / 255.0, green: 5.0 / 255.0, blue: 5.0 / 255.0, alpha: 1),
        transparencyAlpha: tuningValue("settingsGlassSidebarOpacity", default: 0.25)
    ) }

    static let workspaceBorder = adaptive(
        light: NSColor.black.withAlphaComponent(0.055),
        dark: NSColor.white.withAlphaComponent(0.05)
    )

    static let workspaceShadow = adaptive(
        light: NSColor.clear,
        dark: NSColor.black.withAlphaComponent(0.16)
    )

    // AGENTS: Opaque values must match windowShell. Transparent must stay clear so sidebarChromeWash can paint chrome and corner gaps the same.
    static var sidebar: Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let transparent = UserDefaults.standard.bool(forKey: "settingsTransparencyEnabled")
            if transparent {
                return .clear
            }
            return dark
                ? NSColor(red: 4.0 / 255.0, green: 5.0 / 255.0, blue: 5.0 / 255.0, alpha: 1)
                : NSColor(red: 213.0 / 255.0, green: 214.0 / 255.0, blue: 208.0 / 255.0, alpha: 1)
        })
    }

    static var card: Color { adaptive(
        light: NSColor(red: 242.0 / 255.0, green: 242.0 / 255.0, blue: 242.0 / 255.0, alpha: 1),
        dark: NSColor(red: 18.0 / 255.0, green: 20.0 / 255.0, blue: 20.0 / 255.0, alpha: 1),
        transparencyAlpha: tuningValue("settingsGlassCardOpacity", default: 0.44)
    ) }

    static var cardHover: Color { adaptive(
        light: NSColor(red: 248.0 / 255.0, green: 248.0 / 255.0, blue: 248.0 / 255.0, alpha: 1),
        dark: NSColor(red: 22.0 / 255.0, green: 24.0 / 255.0, blue: 24.0 / 255.0, alpha: 1),
        transparencyAlpha: min(tuningValue("settingsGlassCardOpacity", default: 0.44) + 0.06, 1)
    ) }

    static var chip: Color { adaptive(
        light: NSColor.white.withAlphaComponent(0.82),
        dark: NSColor.white.withAlphaComponent(0.075),
        transparencyAlpha: tuningValue("settingsGlassControlOpacity", default: 0.58)
    ) }

    static let subtleFill = adaptive(
        light: NSColor(red: 17.0 / 255.0, green: 19.0 / 255.0, blue: 19.0 / 255.0, alpha: 0.035),
        dark: NSColor.white.withAlphaComponent(0.055)
    )

    static var subtleFillStrong: Color { adaptive(
        light: NSColor.white.withAlphaComponent(0.82),
        dark: NSColor.white.withAlphaComponent(0.075),
        transparencyAlpha: tuningValue("settingsGlassControlOpacity", default: 0.58)
    ) }

    static let border = adaptive(
        light: NSColor.black.withAlphaComponent(0.055),
        dark: NSColor.white.withAlphaComponent(0.075)
    )

    static let divider = adaptive(
        light: NSColor.black.withAlphaComponent(0.07),
        dark: NSColor.white.withAlphaComponent(0.07)
    )

    static let sidebarBorder = adaptive(
        light: NSColor.black.withAlphaComponent(0.06),
        dark: NSColor.white.withAlphaComponent(0.065)
    )

    static let primaryText = adaptive(
        light: NSColor(red: 20.0 / 255.0, green: 22.0 / 255.0, blue: 22.0 / 255.0, alpha: 1),
        dark: NSColor(red: 241.0 / 255.0, green: 242.0 / 255.0, blue: 238.0 / 255.0, alpha: 1)
    )

    static let secondaryText = adaptive(
        light: NSColor(red: 17.0 / 255.0, green: 19.0 / 255.0, blue: 19.0 / 255.0, alpha: 0.58),
        dark: NSColor(red: 241.0 / 255.0, green: 242.0 / 255.0, blue: 238.0 / 255.0, alpha: 0.58)
    )

    static let tertiaryText = adaptive(
        light: NSColor(red: 17.0 / 255.0, green: 19.0 / 255.0, blue: 19.0 / 255.0, alpha: 0.38),
        dark: NSColor(red: 241.0 / 255.0, green: 242.0 / 255.0, blue: 238.0 / 255.0, alpha: 0.36)
    )

    static var selectedSidebarFill: Color { adaptive(
        light: NSColor.white.withAlphaComponent(0.82),
        dark: NSColor(red: 31.0 / 255.0, green: 31.0 / 255.0, blue: 31.0 / 255.0, alpha: 1),
        transparencyAlpha: tuningValue("settingsGlassSelectionOpacity", default: 0.52)
    ) }

    static let selectedSidebarText = adaptive(
        light: NSColor(red: 20.0 / 255.0, green: 22.0 / 255.0, blue: 22.0 / 255.0, alpha: 1),
        dark: NSColor(red: 241.0 / 255.0, green: 242.0 / 255.0, blue: 238.0 / 255.0, alpha: 1)
    )

    static let sidebarSelectionRail = adaptive(
        light: NSColor(red: 220.0 / 255.0, green: 247.0 / 255.0, blue: 99.0 / 255.0, alpha: 1),
        dark: NSColor(red: 241.0 / 255.0, green: 242.0 / 255.0, blue: 238.0 / 255.0, alpha: 0.9)
    )

    // Lime works as a fill/accent in light mode, but not as small text on pale surfaces.
    static let accentText = adaptive(
        light: NSColor(red: 67.0 / 255.0, green: 80.0 / 255.0, blue: 88.0 / 255.0, alpha: 1),
        dark: NSColor(red: 220.0 / 255.0, green: 247.0 / 255.0, blue: 99.0 / 255.0, alpha: 1)
    )

    static let sidebarHoverFill = adaptive(
        light: NSColor.white.withAlphaComponent(0.56),
        dark: NSColor.white.withAlphaComponent(0.055)
    )

    static var controlFill: Color { adaptive(
        light: NSColor.white.withAlphaComponent(0.82),
        dark: NSColor.white.withAlphaComponent(0.07),
        transparencyAlpha: tuningValue("settingsGlassControlOpacity", default: 0.58)
    ) }

    static let cardShadow = adaptive(
        light: NSColor.black.withAlphaComponent(0.075),
        dark: NSColor.black.withAlphaComponent(0.22)
    )

    static let cardHighlight = adaptive(
        light: NSColor.white.withAlphaComponent(0.82),
        dark: NSColor.white.withAlphaComponent(0.10)
    )

    static let rowIconFill = adaptive(
        light: NSColor.black.withAlphaComponent(0.04),
        dark: NSColor.white.withAlphaComponent(0.05)
    )

    static let rowIconText = adaptive(
        light: NSColor(red: 67.0 / 255.0, green: 80.0 / 255.0, blue: 88.0 / 255.0, alpha: 0.84),
        dark: NSColor(red: 241.0 / 255.0, green: 242.0 / 255.0, blue: 238.0 / 255.0, alpha: 0.68)
    )
}

struct TokenCentralBrandMark: View {
    var size: CGFloat = 32

    var body: some View {
        Image(nsImage: NSImage(named: NSImage.applicationIconName) ?? NSImage())
            .resizable()
            .interpolation(.high)
            .antialiased(true)
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}


struct TokenCentralSettingsScrollEdgeBlur: View {
    let edge: TokenCentralProgressiveBlurEdge

    var body: some View {
        TokenCentralProgressiveBlur(
            edge: edge,
            maxBlurRadius: edge == .top ? 15 : 18
        )
        .frame(height: edge == .top ? 56 : 68)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct SettingsContentFrameKey: PreferenceKey {
    static let defaultValue: CGRect = .zero

    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next != .zero {
            value = next
        }
    }
}

struct SettingsPage<Content: View>: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey?
    let content: Content

    @State private var contentFrame: CGRect = .zero
    @State private var viewportHeight: CGFloat = 0

    init(title: LocalizedStringKey, subtitle: LocalizedStringKey? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content()
    }

    var body: some View {
        GeometryReader { viewport in
            ZStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        pageHeader
                        content
                    }
                    .frame(maxWidth: 890, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(.horizontal, 48)
                    .padding(.top, 50)
                    .padding(.bottom, 82)
                    .background(
                        GeometryReader { contentProxy in
                            Color.clear.preference(
                                key: SettingsContentFrameKey.self,
                                value: contentProxy.frame(in: .named("TokenCentralSettingsScroll"))
                            )
                        }
                    )
                }
                .coordinateSpace(name: "TokenCentralSettingsScroll")
                .scrollIndicators(.hidden)

                VStack(spacing: 0) {
                    TokenCentralSettingsScrollEdgeBlur(edge: .top)
                        .opacity(showTopBlur ? 1 : 0)

                    Spacer(minLength: 0)

                    TokenCentralSettingsScrollEdgeBlur(edge: .bottom)
                        .opacity(showBottomBlur ? 1 : 0)
                }
                .animation(.easeOut(duration: 0.16), value: showTopBlur)
                .animation(.easeOut(duration: 0.16), value: showBottomBlur)
                .allowsHitTesting(false)
            }
            .onAppear {
                viewportHeight = viewport.size.height
            }
            .onChange(of: viewport.size.height) { _, newHeight in
                viewportHeight = newHeight
            }
            .onPreferenceChange(SettingsContentFrameKey.self) { newFrame in
                contentFrame = newFrame
            }
        }
    }

    private var isScrollable: Bool {
        contentFrame.height > viewportHeight + 2
    }

    // Edge blur is a scroll affordance, not decoration. It only appears when
    // there is actually hidden content beyond that edge.
    private var showTopBlur: Bool {
        isScrollable && contentFrame.minY < -3
    }

    private var showBottomBlur: Bool {
        isScrollable && contentFrame.maxY > viewportHeight + 3
    }

    private var pageHeader: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.system(size: 36, weight: .semibold))
                .tracking(-1.35)
                .foregroundStyle(TokenCentralSettingsTheme.primaryText)

            Text(subtitle ?? defaultSubtitle)
                .font(.system(size: 14.5, weight: .regular))
                .foregroundStyle(TokenCentralSettingsTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 610, alignment: .leading)
        }
        .padding(.leading, 1)
        .padding(.bottom, 3)
    }

    private var defaultSubtitle: LocalizedStringKey {
        "Tune TokenCentral to fit the way you work."
    }
}

struct SettingsGroup<Content: View>: View {
    let title: LocalizedStringKey?
    let content: Content
    @State private var isHovered = false

    init(_ title: LocalizedStringKey? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                HStack {
                    Text(title)
                        .textCase(.uppercase)
                        .font(.system(size: 9.5, weight: .bold))
                        .tracking(0.95)
                        .foregroundStyle(TokenCentralSettingsTheme.secondaryText)
                        .padding(.horizontal, 14)
                        .frame(height: 30)
                        .background(
                            Capsule(style: .continuous)
                                .fill(TokenCentralSettingsTheme.chip)
                        )
                        .overlay {
                            Capsule(style: .continuous)
                                .stroke(TokenCentralSettingsTheme.border, lineWidth: 0.7)
                        }
                    Spacer()
                }
                .padding(.horizontal, 22)
                .padding(.top, 20)
                .padding(.bottom, 10)
            }

            VStack(spacing: 0) {
                content
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(isHovered ? TokenCentralSettingsTheme.cardHover : TokenCentralSettingsTheme.card)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .stroke(TokenCentralSettingsTheme.border, lineWidth: 1)
        }
        .overlay(alignment: .top) {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .stroke(TokenCentralSettingsTheme.cardHighlight, lineWidth: 0.75)
                .mask(
                    LinearGradient(colors: [.white, .clear], startPoint: .top, endPoint: .center)
                )
                .allowsHitTesting(false)
        }
        .shadow(color: TokenCentralSettingsTheme.cardShadow.opacity(isHovered ? 0.95 : 0.62), radius: isHovered ? 28 : 18, y: isHovered ? 12 : 8)
        .animation(.easeOut(duration: 0.18), value: isHovered)
        .onHover { isHovered = $0 }
    }
}

struct SettingsRow<Accessory: View>: View {
    let icon: String
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey?
    let accentedIcon: Bool
    let accessory: Accessory

    init(
        icon: String,
        title: LocalizedStringKey,
        subtitle: LocalizedStringKey? = nil,
        accentedIcon: Bool = false,
        @ViewBuilder accessory: () -> Accessory
    ) {
        self.icon = icon
        self.title = title
        self.subtitle = subtitle
        self.accentedIcon = accentedIcon
        self.accessory = accessory()
    }

    /// Rows whose subtitle is dynamic or already localized — error messages, statuses.
    /// A catalog miss renders the key as written, so the text shows verbatim.
    init(
        icon: String,
        title: LocalizedStringKey,
        verbatimSubtitle: String?,
        accentedIcon: Bool = false,
        @ViewBuilder accessory: () -> Accessory
    ) {
        self.init(
            icon: icon,
            title: title,
            subtitle: verbatimSubtitle.map { value in LocalizedStringKey(value) },
            accentedIcon: accentedIcon,
            accessory: accessory
        )
    }

    var body: some View {
        HStack(spacing: 13) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(accentedIcon ? TokenCentralSettingsTheme.deepBlack : TokenCentralSettingsTheme.rowIconFill)
                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(accentedIcon ? TokenCentralSettingsTheme.limeCream : TokenCentralSettingsTheme.rowIconText)
            }
            .frame(width: 34, height: 34)
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(TokenCentralSettingsTheme.border.opacity(accentedIcon ? 0 : 1), lineWidth: 1)
            }
            .shadow(color: .black.opacity(accentedIcon ? 0.07 : 0.02), radius: 3, y: 1)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(TokenCentralSettingsTheme.primaryText)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(TokenCentralSettingsTheme.secondaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 18)
            accessory
        }
        .padding(.horizontal, 22)
        .frame(minHeight: subtitle == nil ? 66 : 80)
        .contentShape(Rectangle())
    }
}

struct SettingsDivider: View {
    var body: some View {
        Rectangle()
            .fill(TokenCentralSettingsTheme.divider)
            .frame(height: 1)
            .padding(.leading, 67)
            .padding(.trailing, 22)
    }
}


import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// Reeltinee's look (Branding/UI-MOTIF.md, Branding/tokens/reeltinee.json):
// dark only, two themes with the same layout, Mid-Century Modern by
// default and Sunset Matinee the alternative. The app's colours
// (Color.ink, Color.cream, ...) read the chosen theme; RootView rebuilds
// the screens when it changes, so every view picks the new one up.

/// One theme's colour tokens, as 0xRRGGBB. Every text pair passes WCAG AA
/// (Branding/tools/contrast.py; re-run it after any change here).
struct Palette: Equatable {
    let background: UInt32
    let surface: UInt32
    let surfaceRaised: UInt32
    let text: UInt32
    let textMuted: UInt32
    let accentText: UInt32
    let action: UInt32
    let actionText: UInt32
    let progress: UInt32
    let highlight: UInt32
    let focus: UInt32
    let live: UInt32
    let liveText: UInt32

    /// The same theme under Increase Contrast: text brighter, muted text
    /// and accents closer to it, the page darker (and the dark text on
    /// filled buttons with it). Muted text then passes 5.7:1 on every
    /// surface, accents 4.6:1, in both themes.
    var increased: Palette {
        let page = Self.mix(background, 0x000000, 0.35)
        return Palette(background: page, surface: surface, surfaceRaised: surfaceRaised,
                       text: Self.mix(text, 0xFFFFFF, 0.5), textMuted: Self.mix(textMuted, text, 0.55),
                       accentText: Self.mix(accentText, 0xFFFFFF, 0.3),
                       action: action, actionText: page, progress: Self.mix(progress, 0xFFFFFF, 0.3),
                       highlight: highlight, focus: Self.mix(focus, 0xFFFFFF, 0.5), live: live, liveText: page)
    }

    /// a toward b by t (0...1), channel by channel.
    static func mix(_ a: UInt32, _ b: UInt32, _ t: Double) -> UInt32 {
        [16, 8, 0].reduce(UInt32(0)) { out, shift in
            let x = Double((a >> UInt32(shift)) & 0xFF), y = Double((b >> UInt32(shift)) & 0xFF)
            return out | (UInt32((x * (1 - t) + y * t).rounded()) << UInt32(shift))
        }
    }
}

enum AppTheme: String, CaseIterable, Identifiable {
    case midCenturyModern
    case sunsetMatinee

    var id: String { rawValue }

    var title: String {
        switch self {
        case .midCenturyModern: "Mid-Century Modern"
        case .sunsetMatinee: "Sunset Matinee"
        }
    }

    var palette: Palette {
        switch self {
        case .midCenturyModern:
            Palette(background: 0x102B2D, surface: 0x15484A, surfaceRaised: 0x1D5A5C,
                    text: 0xF7E9DB, textMuted: 0xB6D1CE, accentText: 0xF49A85,
                    action: 0xE9705C, actionText: 0x102B2D, progress: 0xF49A85,
                    highlight: 0xF6B347, focus: 0xF7E9DB, live: 0xE9705C, liveText: 0x102B2D)
        case .sunsetMatinee:
            Palette(background: 0x201521, surface: 0x36243D, surfaceRaised: 0x4A3152,
                    text: 0xF6E8D6, textMuted: 0xD5BCCF, accentText: 0xF6B347,
                    action: 0xF6B347, actionText: 0x201521, progress: 0xF6B347,
                    highlight: 0xF6B347, focus: 0xF6E8D6, live: 0xF6B347, liveText: 0x201521)
        }
    }

    /// The wordmark drawn in this theme's headers.
    var wordmark: String {
        switch self {
        case .midCenturyModern: "Wordmark"
        case .sunsetMatinee: "WordmarkSunset"
        }
    }

    static let defaultsKey = "theme"

    /// The theme chosen in Settings (UserDefaults, as the app's other
    /// settings); `-theme sunsetMatinee` on the command line also sets it.
    static var stored: AppTheme {
        UserDefaults.standard.string(forKey: defaultsKey).flatMap(AppTheme.init(rawValue:)) ?? .midCenturyModern
    }
}

/// The theme in use, for the colours to read.
enum Theme {
    nonisolated(unsafe) static var current: AppTheme = .stored
    /// Increase Contrast is on (Accessibility, Display & Text Size; on
    /// Apple TV, Accessibility, Display): the palette's `increased` form,
    /// and stronger shades over art.
    nonisolated(unsafe) static var increasedContrast = false
    static var palette: Palette { increasedContrast ? current.palette.increased : current.palette }
}

/// Settings' theme switch. Changing it saves the choice, points the
/// colours at it, and re-themes the system bars; RootView rebuilds the
/// screens on `theme`.
@MainActor
final class ThemeStore: ObservableObject {
    static let shared = ThemeStore()

    @Published var theme: AppTheme {
        didSet {
            guard theme != oldValue else { return }
            UserDefaults.standard.set(theme.rawValue, forKey: AppTheme.defaultsKey)
            Theme.current = theme
            Appearance.apply()
        }
    }

    /// Increase Contrast, as the colours read it. RootView rebuilds the
    /// screens on it, as on `theme`.
    @Published private(set) var increasedContrast: Bool

    private init() {
        theme = Theme.current
        #if canImport(UIKit)
        let on = UIAccessibility.isDarkerSystemColorsEnabled
        #else
        let on = false
        #endif
        Theme.increasedContrast = on
        increasedContrast = on
        #if canImport(UIKit)
        NotificationCenter.default.addObserver(forName: UIAccessibility.darkerSystemColorsStatusDidChangeNotification,
                                               object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { ThemeStore.shared.readContrast() }
        }
        #endif
    }

    private func readContrast() {
        #if canImport(UIKit)
        let on = UIAccessibility.isDarkerSystemColorsEnabled
        guard on != increasedContrast else { return }
        Theme.increasedContrast = on
        increasedContrast = on
        Appearance.apply()
        #endif
    }
}

// MARK: - Colours

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }

    /// The page: the theme's background.
    static var ink: Color { Color(hex: Theme.palette.background) }
    /// Grouped rows, cards, sheets.
    static var inkRaised: Color { Color(hex: Theme.palette.surface) }
    /// Pressed or raised cards, a progress bar's track.
    static var inkHigh: Color { Color(hex: Theme.palette.surfaceRaised) }
    /// Primary text and icons.
    static var cream: Color { Color(hex: Theme.palette.text) }
    /// Metadata, secondary labels.
    static var creamMuted: Color { Color(hex: Theme.palette.textMuted) }
    /// Links, "See all", selected states.
    static var accentText: Color { Color(hex: Theme.palette.accentText) }
    /// Filled primary buttons.
    static var action: Color { Color(hex: Theme.palette.action) }
    /// Text and icons on `action`.
    static var actionText: Color { Color(hex: Theme.palette.actionText) }
    /// "NOW SHOWING" eyebrows and sparkles: decoration and large text only.
    static var highlight: Color { Color(hex: Theme.palette.highlight) }
    /// Focus outlines on Apple TV, selection outlines on iPhone.
    static var focusRing: Color { Color(hex: Theme.palette.focus) }
    /// The LIVE badge, and the text on it.
    static var reeltineeLive: Color { Color(hex: Theme.palette.live) }
    static var liveText: Color { Color(hex: Theme.palette.liveText) }
    /// Watch progress, the scrubber's fill.
    static var reeltineeProgress: Color { Color(hex: Theme.palette.progress) }
    /// Secondary text over art (a hero's year and runtime): translucent
    /// white, or under Increase Contrast the full text colour.
    static var overArt: Color { Theme.increasedContrast ? cream : .white.opacity(0.78) }
    /// A dark plate behind a label on art (a card's channel number).
    static var plate: Color { .black.opacity(Theme.increasedContrast ? 0.75 : 0.45) }
}

#if canImport(UIKit)
extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}
#endif

// MARK: - Type

/// Barlow Condensed for display (titles, section headers, eyebrows,
/// pairing codes) and DM Sans for everything read, both SIL OFL 1.1 and
/// bundled (Support/Shared/Fonts, with their licences). Sizes follow the
/// text styles, so Dynamic Type still scales them; a font that didn't load
/// falls back to the system's at the same size.
enum BrandFont {
    enum Family { case display, ui }

    static func name(_ family: Family, _ weight: Font.Weight) -> String {
        switch family {
        case .display:
            if weight == .bold || weight == .heavy || weight == .black { return "BarlowCondensed-Bold" }
            if weight == .semibold { return "BarlowCondensed-SemiBold" }
            return "BarlowCondensed-Medium"
        case .ui:
            if weight == .bold || weight == .heavy || weight == .black || weight == .semibold { return "DMSans-Bold" }
            if weight == .medium { return "DMSans-Medium" }
            return "DMSans-Regular"
        }
    }

    /// The bundled fonts, as UIAppFonts lists them.
    static let files = [
        "BarlowCondensed-Medium.ttf", "BarlowCondensed-SemiBold.ttf", "BarlowCondensed-Bold.ttf",
        "DMSans-Regular.ttf", "DMSans-Medium.ttf", "DMSans-Bold.ttf",
    ]

    static func available(_ name: String) -> Bool {
        #if canImport(UIKit)
        return UIFont(name: name, size: 12) != nil
        #else
        return false
        #endif
    }

    /// A text style's size at the default text size.
    static func size(_ style: Font.TextStyle) -> CGFloat {
        #if os(tvOS)
        return switch style {
        case .largeTitle, .title: 76
        case .title2: 57
        case .title3: 48
        case .headline: 38
        case .callout: 31
        case .body, .subheadline, .footnote: 29
        case .caption: 25
        case .caption2: 23
        default: 29
        }
        #else
        return switch style {
        case .largeTitle: 34
        case .title: 28
        case .title2: 22
        case .title3: 20
        case .headline, .body: 17
        case .callout: 16
        case .subheadline: 15
        case .footnote: 13
        case .caption: 12
        case .caption2: 11
        default: 17
        }
        #endif
    }

    static func font(_ family: Family, _ weight: Font.Weight, size: CGFloat, relativeTo style: Font.TextStyle) -> Font {
        let name = name(family, weight)
        let font = Font.custom(name, size: size, relativeTo: style)
        return available(name) ? font : font.weight(weight)
    }

    #if canImport(UIKit)
    /// The same for UIKit (the navigation and tab bars), scaled by UIFontMetrics.
    static func uiFont(_ family: Family, _ weight: Font.Weight, size: CGFloat, style: UIFont.TextStyle) -> UIFont {
        let base = UIFont(name: name(family, weight), size: size) ?? .systemFont(ofSize: size)
        return UIFontMetrics(forTextStyle: style).scaledFont(for: base)
    }
    #endif
}

extension Font {
    /// Interface text (DM Sans) at a text style's size.
    static func ui(_ style: Font.TextStyle = .body, _ weight: Font.Weight = .regular) -> Font {
        BrandFont.font(.ui, weight, size: BrandFont.size(style), relativeTo: style)
    }

    static func ui(size: CGFloat, _ weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .body) -> Font {
        BrandFont.font(.ui, weight, size: size, relativeTo: style)
    }

    /// Display type (Barlow Condensed) at a text style's size.
    static func display(_ style: Font.TextStyle, _ weight: Font.Weight = .semibold) -> Font {
        BrandFont.font(.display, weight, size: BrandFont.size(style), relativeTo: style)
    }

    static func display(size: CGFloat, _ weight: Font.Weight = .semibold, relativeTo style: Font.TextStyle = .title) -> Font {
        BrandFont.font(.display, weight, size: size, relativeTo: style)
    }

    /// A text style in the brand: display for the large titles (the
    /// condensed face runs smaller, so a touch larger), interface for the rest.
    static func brand(_ style: Font.TextStyle, _ weight: Font.Weight? = nil) -> Font {
        switch style {
        case .largeTitle, .title, .title2:
            return BrandFont.font(.display, weight ?? .semibold, size: BrandFont.size(style) * 1.12, relativeTo: style)
        case .headline:
            return .ui(style, weight ?? .bold)
        default:
            return .ui(style, weight ?? .regular)
        }
    }
}

/// Section headers: Barlow Condensed SemiBold, 22 pt on iPhone, 36 on Apple TV.
enum BrandType {
    #if os(tvOS)
    static let sectionHeader = Font.display(size: 36, .semibold, relativeTo: .title3)
    static let eyebrow = Font.display(size: 26, .medium, relativeTo: .headline)
    #else
    static let sectionHeader = Font.display(size: 22, .semibold, relativeTo: .title2)
    static let eyebrow = Font.display(size: 14, .medium, relativeTo: .subheadline)
    #endif
}

extension View {
    /// "NOW SHOWING": Barlow Condensed Medium in caps, tracked about 0.2 em, in `highlight`.
    func eyebrowStyle() -> some View {
        font(BrandType.eyebrow)
            .textCase(.uppercase)
            #if os(tvOS)
            .tracking(5)
            #else
            .tracking(2.8)
            #endif
            .foregroundStyle(Color.highlight)
    }
}

// MARK: - System bars

/// Themes the UIKit bars SwiftUI draws (iPhone's tab bar, navigation
/// titles). Apple TV keeps the system's own tab bar, tinted.
enum Appearance {
    @MainActor
    static func apply() {
        #if os(iOS)
        let p = Theme.palette
        let tab = UITabBarAppearance()
        tab.configureWithOpaqueBackground()
        tab.backgroundColor = UIColor(hex: p.background)
        tab.shadowColor = UIColor(hex: p.surface)
        let label = BrandFont.uiFont(.ui, .medium, size: 10, style: .caption2)
        for item in [tab.stackedLayoutAppearance, tab.inlineLayoutAppearance, tab.compactInlineLayoutAppearance] {
            item.normal.iconColor = UIColor(hex: p.textMuted)
            item.normal.titleTextAttributes = [.foregroundColor: UIColor(hex: p.textMuted), .font: label]
            item.selected.iconColor = UIColor(hex: p.accentText)
            item.selected.titleTextAttributes = [.foregroundColor: UIColor(hex: p.accentText), .font: label]
        }
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab

        let nav = UINavigationBar.appearance()
        nav.largeTitleTextAttributes = [
            .foregroundColor: UIColor(hex: p.text),
            .font: BrandFont.uiFont(.display, .semibold, size: 38, style: .largeTitle),
        ]
        nav.titleTextAttributes = [
            .foregroundColor: UIColor(hex: p.text),
            .font: BrandFont.uiFont(.ui, .bold, size: 17, style: .headline),
        ]
        #endif
    }
}

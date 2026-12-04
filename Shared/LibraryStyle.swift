import SwiftUI
#if os(iOS)
import UIKit
#endif

// The library's look, in the Reeltinee theme (Theme.swift): the dark page,
// filled primary buttons in `action`, outlined secondary ones, capsule
// chips with the chosen one filled cream, and pulsing blocks while things
// load.

extension Color {
    /// The hero's eyebrow.
    static var reeltineeEyebrow: Color { .highlight }
    /// A title yet to come out: its poster's date badge.
    static var reeltineeComing: Color { .highlight }
    /// "Coming Dec 12" on a title's page.
    static var reeltineeComingText: Color { .accentText }

    /// A dark color of the title's own, behind art that hasn't come (the web's tint()).
    static func tint(for title: String) -> Color {
        var hash: UInt32 = 5381
        for byte in title.utf8 { hash = (hash &* 33) &+ UInt32(byte) }
        return Color(hue: Double(hash % 360) / 360, saturation: 0.35, brightness: 0.22)
    }
}

/// Sizes of the library's pieces.
enum LibraryMetrics {
    #if os(tvOS)
    static let poster: CGFloat = 240
    static let wide: CGFloat = 448
    static let thumb: CGFloat = 320
    static let spacing: CGFloat = 40
    static let gutter: CGFloat = 80
    static let rowGap: CGFloat = 56
    static let corner: CGFloat = 16
    static let buttonHeight: CGFloat = 66
    static let buttonCorner: CGFloat = 20
    static let buttonPad: CGFloat = 36
    static let buttonFont = Font.ui(.headline, .bold)
    static let heroTitle: CGFloat = 76
    static let shelfTitle = BrandType.sectionHeader
    /// How far a focused card reaches past its frame: the system's lift
    /// (about 5% each side of a 448 pt card) plus the focus ring, 12 pt out
    /// and grown with the lift. A shelf keeps at
    /// least this much room at its ends.
    static let focusOverflow: CGFloat = 40
    /// A shelf's room above and below its cards, so the lifted card and its
    /// ring are never cut by the row.
    static let shelfPadV: CGFloat = 44
    /// From a card to the title under it: clear of the focus lift.
    static let titleGap: CGFloat = 36
    #else
    /// iPad: larger pieces for the larger screen; the grids and shelves
    /// fit as many as the width takes (Split View and Slide Over included).
    static let pad = UIDevice.current.userInterfaceIdiom == .pad
    static let poster: CGFloat = pad ? 160 : 116
    static let wide: CGFloat = pad ? 320 : 232
    static let thumb: CGFloat = pad ? 180 : 132
    static let spacing: CGFloat = pad ? 16 : 10
    static let gutter: CGFloat = pad ? 32 : 16
    static let rowGap: CGFloat = pad ? 40 : 30
    static let corner: CGFloat = 10
    static let buttonHeight: CGFloat = pad ? 52 : 46
    static let buttonCorner: CGFloat = 14
    static let buttonPad: CGFloat = pad ? 28 : 20
    static let buttonFont = Font.ui(.body, .bold)
    static let heroTitle: CGFloat = pad ? 48 : 34
    static let shelfTitle = BrandType.sectionHeader
    /// The tallest the hero gets upright: iPad's screen is taller.
    static let heroCap: CGFloat = pad ? 680 : 520
    static let focusOverflow: CGFloat = 0
    static let shelfPadV: CGFloat = 8
    static let titleGap: CGFloat = 10
    #endif
    /// A shelf's room at its ends: the gutter, and never less than a
    /// focused card's reach.
    static var shelfPadH: CGFloat { max(gutter, focusOverflow) }
    /// The smallest a tap target may be (HIG: 44 by 44 pt).
    static let minTarget: CGFloat = 44
}

// MARK: - Buttons

/// The hero's and title pages' buttons: "Play" filled in the theme's
/// `action`, "More info" outlined in cream. On Apple TV the system's
/// focus: the focused one fills with `action` and lifts.
struct PillButtonStyle: ButtonStyle {
    enum Kind { case primary, glass }
    var kind: Kind = .primary
    /// Stretches across the room it's given (iPhone's side-by-side pair).
    var fill = false

    func makeBody(configuration: Configuration) -> some View {
        PillButtonBody(configuration: configuration, kind: kind, fill: fill)
    }
}

private struct PillButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: PillButtonStyle.Kind
    let fill: Bool
    @Environment(\.isFocused) private var focused
    @Environment(\.isEnabled) private var enabled
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: LibraryMetrics.buttonCorner, style: .continuous)
    }

    /// Filled in `action`: focused on Apple TV, or iPhone's primary button.
    private var filled: Bool {
        #if os(tvOS)
        return focused
        #else
        return kind == .primary
        #endif
    }

    var body: some View {
        configuration.label
            .font(LibraryMetrics.buttonFont)
            // At accessibility text sizes a label wraps rather than being cut.
            .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
            .multilineTextAlignment(.center)
            .padding(.horizontal, LibraryMetrics.buttonPad)
            .frame(maxWidth: fill ? .infinity : nil, minHeight: LibraryMetrics.buttonHeight)
            .foregroundStyle(filled ? Color.actionText : Color.cream)
            .background { fillView }
            .clipShape(shape)
            .overlay {
                if !filled && kind == .glass {
                    shape.strokeBorder(Color.cream.opacity(0.85), lineWidth: 1.5)
                }
            }
            // Disabled (Continue with no address, Checking…): dimmed, so it
            // doesn't look like it would do something.
            .opacity(enabled ? 1 : 0.45)
            .scaleEffect(focused ? 1.08 : (configuration.isPressed ? 0.97 : 1))
            .shadow(color: .black.opacity(focused ? 0.45 : 0), radius: 20, y: 10)
            .animation(.easeOut(duration: 0.18), value: focused)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }

    @ViewBuilder
    private var fillView: some View {
        if filled {
            Color.action.opacity(configuration.isPressed ? 0.85 : 1)
        } else if kind == .primary {
            // Apple TV's primary button, unfocused.
            Color.inkHigh
        } else if reduceTransparency || Theme.increasedContrast {
            // Reduce Transparency or Increase Contrast: the art barely shows through.
            Color.ink.opacity(configuration.isPressed ? 0.7 : 0.85)
        } else {
            Color.ink.opacity(configuration.isPressed ? 0.6 : 0.35)
        }
    }
}

/// A filter chip: a capsule, filled cream when chosen (`action` under focus).
struct ChipButtonStyle: ButtonStyle {
    let on: Bool

    func makeBody(configuration: Configuration) -> some View {
        ChipButtonBody(configuration: configuration, on: on)
    }
}

private struct ChipButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let on: Bool
    @Environment(\.isFocused) private var focused

    var body: some View {
        configuration.label
            #if os(tvOS)
            .font(.brand(.callout, .semibold))
            .padding(.horizontal, 28)
            .padding(.vertical, 14)
            #else
            .font(.brand(.subheadline, .semibold))
            .padding(.horizontal, 15)
            .padding(.vertical, 8)
            #endif
            .lineLimit(1)
            .foregroundStyle(focused ? Color.actionText : on ? Color.ink : Color.cream)
            .background(focused ? Color.action : on ? Color.cream
                                : configuration.isPressed ? Color.inkHigh : Color.inkRaised,
                        in: Capsule())
            // Focused and chosen: a cream ring, so focus doesn't hide which one is chosen.
            .overlay {
                if focused && on {
                    Capsule().strokeBorder(Color.focusRing, lineWidth: 4).padding(-6)
                        .accessibilityHidden(true)
                }
            }
            .scaleEffect(focused ? 1.1 : 1)
            .shadow(color: .black.opacity(focused ? 0.4 : 0), radius: 12, y: 6)
            .animation(.easeOut(duration: 0.16), value: focused)
            .animation(.easeOut(duration: 0.16), value: on)
    }
}

/// A row that's a button (an episode, an action): a soft highlight when
/// pressed, and on Apple TV when focused.
struct RowButtonStyle: ButtonStyle {
    var corner: CGFloat = LibraryMetrics.corner + 4

    func makeBody(configuration: Configuration) -> some View {
        RowButtonBody(configuration: configuration, corner: corner)
    }
}

private struct RowButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let corner: CGFloat
    @Environment(\.isFocused) private var focused

    var body: some View {
        configuration.label
            .background(Color.cream.opacity(focused ? 0.16 : configuration.isPressed ? 0.07 : 0),
                        in: RoundedRectangle(cornerRadius: corner, style: .continuous))
            // Apple TV: the brand's cream outline too, to read from across the room.
            .overlay {
                if focused {
                    RoundedRectangle(cornerRadius: corner, style: .continuous)
                        .strokeBorder(Color.focusRing, lineWidth: 4)
                        .accessibilityHidden(true)
                }
            }
            .scaleEffect(focused ? 1.04 : 1)
            .shadow(color: .black.opacity(focused ? 0.35 : 0), radius: 16, y: 8)
            .animation(.easeOut(duration: 0.16), value: focused)
    }
}

extension View {
    /// Cards lift under the Siri Remote's focus; on iPhone they dim a touch when pressed.
    @ViewBuilder
    func libraryCard() -> some View {
        #if os(tvOS)
        buttonStyle(.card).modifier(FocusRing())
        #else
        buttonStyle(PressableCardStyle())
        #endif
    }
}

#if os(tvOS)
/// Apple TV's focused card: the system's lift and parallax, plus a cream
/// outline (the theme's `focus`) 5 pt wide and 7 pt outside the card,
/// grown with the lift.
private struct FocusRing: ViewModifier {
    @FocusState private var focused: Bool
    static let width: CGFloat = 5
    static let gap: CGFloat = 7

    func body(content: Content) -> some View {
        content
            .focused($focused)
            .overlay {
                RoundedRectangle(cornerRadius: LibraryMetrics.corner + Self.gap + Self.width, style: .continuous)
                    .strokeBorder(Color.focusRing, lineWidth: Self.width)
                    .padding(-(Self.gap + Self.width))
                    .scaleEffect(focused ? 1.1 : 1)
                    .opacity(focused ? 1 : 0)
                    .animation(.easeOut(duration: 0.18), value: focused)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
    }
}
#endif

struct PressableCardStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - Loading

/// Gently pulses, for the blocks that stand in while things load.
private struct Pulse: ViewModifier {
    @State private var dim = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(dim ? 0.45 : 1)
            .onAppear {
                // Reduce Motion: a still block.
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { dim = true }
            }
    }
}

extension View {
    func pulsing() -> some View { modifier(Pulse()) }
}

/// A rounded block in the shape of what's coming.
struct SkeletonBlock: View {
    var corner: CGFloat = LibraryMetrics.corner

    var body: some View {
        RoundedRectangle(cornerRadius: corner, style: .continuous)
            .fill(Color.cream.opacity(0.07))
            .pulsing()
            .accessibilityHidden(true)
    }
}

// MARK: - Pieces

/// The Reeltinee wordmark, the theme's artwork (never live text).
/// At least 28 pt high on iPhone and 56 on Apple TV (Branding/UI-MOTIF.md).
struct Wordmark: View {
    #if os(tvOS)
    var height: CGFloat = 64
    #else
    var height: CGFloat = 34
    #endif

    var body: some View {
        Image(Theme.current.wordmark)
            .resizable()
            .scaledToFit()
            .frame(height: height)
            .shadow(color: .black.opacity(0.35), radius: 6, y: 1)
            .accessibilityElement()
            .accessibilityLabel("Reeltinee")
            .accessibilityAddTraits([.isHeader, .isImage])
    }
}

/// The shade over the hero's art (the web's .hero-shade): darker at the
/// top for the status bar, clear in the middle, into the page at the
/// bottom; on a wide screen darker on the left too, behind the text.
struct HeroShade: View {
    var wide = false
    /// Title pages (.detail-shade) are a touch lighter in the middle.
    var detail = false
    /// Apple TV's title pages: the left third held dark behind the text,
    /// clear by two thirds across, as the Apple TV app does.
    var strong = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    /// Increase Contrast or Reduce Transparency: darker behind the text.
    private var firm: Bool { Theme.increasedContrast || reduceTransparency }

    var body: some View {
        ZStack {
            LinearGradient(stops: vertical, startPoint: .top, endPoint: .bottom)
            if wide {
                LinearGradient(stops: strong || firm ? [
                    .init(color: Color.ink.opacity(0.88), location: 0),
                    .init(color: Color.ink.opacity(0.85), location: 0.33),
                    .init(color: Color.ink.opacity(0.4), location: 0.5),
                    .init(color: Color.ink.opacity(0), location: 0.65),
                ] : [
                    .init(color: Color.ink.opacity(0.85), location: 0),
                    .init(color: Color.ink.opacity(0.3), location: 0.45),
                    .init(color: Color.ink.opacity(0), location: 0.7),
                ], startPoint: .leading, endPoint: .trailing)
            }
        }
        .allowsHitTesting(false)
    }

    private var vertical: [Gradient.Stop] {
        if wide {
            return [
                .init(color: Color.ink.opacity(firm ? 0.75 : 0.6), location: 0),
                .init(color: Color.ink.opacity(0), location: 0.18),
                .init(color: Color.ink.opacity(detail ? 0.2 : 0), location: detail ? 0.5 : 0.65),
                .init(color: Color.ink, location: 1),
            ]
        }
        return [
            .init(color: Color.ink.opacity(firm ? 0.75 : 0.6), location: 0),
            .init(color: Color.ink.opacity(firm ? 0.2 : 0), location: 0.2),
            .init(color: Color.ink.opacity(firm ? 0.45 : 0), location: detail ? 0.5 : 0.45),
            .init(color: Color.ink.opacity(firm ? 0.95 : 0.85), location: 0.8),
            .init(color: Color.ink, location: 1),
        ]
    }
}

/// The band behind the status bar once the art has scrolled away, so the
/// clock never sits on a poster.
/// Place it at the top of the safe area: it has no height of its own,
/// and its backgrounds reach up through the status bar.
struct StatusBarScrim: View {
    let shown: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: 0)
            .background(Color.ink.opacity(reduceTransparency ? 1 : 0.88), ignoresSafeAreaEdges: [.top, .horizontal])
            .background(.ultraThinMaterial, ignoresSafeAreaEdges: [.top, .horizontal])
            .opacity(shown ? 1 : 0)
            .animation(.easeOut(duration: 0.2), value: shown)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

// MARK: - Home's item menu

/// What Home's Continue watching and Up next cards offer on a long press
/// (Home sets it; elsewhere the cards have no menu).
struct HomeItemMenu {
    var markPlayed: (LibraryItem) -> Void
    /// Adds a ref (the episode's series, or the film) to the favorites.
    var favorite: (String) -> Void
}

extension EnvironmentValues {
    @Entry var homeItemMenu: HomeItemMenu? = nil
}

private struct HomeItemMenuModifier: ViewModifier {
    let item: LibraryItem
    let play: () -> Void
    @Environment(\.homeItemMenu) private var menu

    /// The favorite goes to an episode's series; a film is its own.
    private var favoriteRef: String? {
        switch item.kind {
        case "movie": return item.ref
        case "episode": return item.series
        default: return nil
        }
    }

    func body(content: Content) -> some View {
        if let menu {
            content.contextMenu {
                Button(item.watched != nil ? "Resume" : "Play", systemImage: "play.fill", action: play)
                if item.kind == "movie" || item.kind == "episode" {
                    Button("Mark as Played", systemImage: "checkmark.circle") { menu.markPlayed(item) }
                }
                if let ref = favoriteRef {
                    Button(item.kind == "episode" ? "Add Show to Favorites" : "Add to Favorites",
                           systemImage: "star") { menu.favorite(ref) }
                }
            }
        } else {
            content
        }
    }
}

extension View {
    /// Home's long-press menu on a Continue watching or Up next card.
    func homeItemMenu(_ item: LibraryItem, play: @escaping () -> Void) -> some View {
        modifier(HomeItemMenuModifier(item: item, play: play))
    }
}

// MARK: - Hero fit

extension EnvironmentValues {
    /// Where a hero's text reports the height it needs (Home's and the
    /// Library's pages grow the hero to fit it).
    /// Keyed by slide, so Home's carousel fits its tallest slide.
    @Entry var heroNeeds: (String, CGFloat) -> Void = { _, _ in }
}

/// A hero's height on iPhone: the page's own, or taller when the text at
/// a large Dynamic Type size needs more, so it never clips or slides
/// under the wordmark and search button (the top inset, the 44 pt
/// target, and a gap). Apple TV has no user text sizes: the page's own.
/// A hero's two buttons. Side by side; on an upright iPhone, stacked
/// full width when either label wouldn't fit its half of the row at its
/// full text size (a long "Resume from 1h 15m", or large text), rather
/// than shrinking or cutting one label beside its neighbor's.
struct HeroButtonRow<Content: View>: View {
    let wide: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        #if os(tvOS)
        HStack(spacing: 16, content: content)
        #else
        if wide {
            HStack(spacing: 16, content: content)
        } else {
            EqualPairLayout(spacing: 10) { content() }
        }
        #endif
    }
}

#if os(iOS)
/// Equal-width columns when every subview's ideal width fits one column;
/// otherwise one full-width row each, stacked.
private struct EqualPairLayout: Layout {
    let spacing: CGFloat

    private func columns(_ subviews: Subviews, width: CGFloat) -> Bool {
        guard subviews.count > 1 else { return true }
        let widest = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        let column = (width - spacing * CGFloat(subviews.count - 1)) / CGFloat(subviews.count)
        return widest <= column
    }

    private func frames(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
        if columns(subviews, width: width) {
            let column = (width - spacing * CGFloat(max(subviews.count - 1, 0))) / CGFloat(max(subviews.count, 1))
            let heights = subviews.map { $0.sizeThatFits(ProposedViewSize(width: column, height: nil)).height }
            let h = heights.max() ?? 0
            return subviews.indices.map { i in
                CGRect(x: CGFloat(i) * (column + spacing), y: 0, width: column, height: h)
            }
        }
        var y: CGFloat = 0
        return subviews.map { sub in
            let h = sub.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
            defer { y += h + spacing }
            return CGRect(x: 0, y: y, width: width, height: h)
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? subviews.map { $0.sizeThatFits(.unspecified).width }.reduce(0, +)
            + spacing * CGFloat(max(subviews.count - 1, 0))
        let rects = frames(subviews, width: width)
        return CGSize(width: width, height: rects.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (sub, r) in zip(subviews, frames(subviews, width: bounds.width)) {
            sub.place(at: CGPoint(x: bounds.minX + r.minX, y: bounds.minY + r.minY),
                      proposal: ProposedViewSize(width: r.width, height: r.height))
        }
    }
}
#endif

enum HeroFit {
    static func height(_ base: CGFloat, needs: CGFloat, topInset: CGFloat) -> CGFloat {
        #if os(iOS)
        guard needs > 0 else { return base }
        return max(base, ceil(needs + topInset + 4 + LibraryMetrics.minTarget + 12))
        #else
        return base
        #endif
    }
}

private struct ReportsHeroNeeds: ViewModifier {
    let id: String
    @Environment(\.heroNeeds) private var needs

    func body(content: Content) -> some View {
        #if os(iOS)
        content
            // Its own height, not squeezed into the hero's frame.
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { needs(id, $0) }
        #else
        content
        #endif
    }
}

extension View {
    /// On a hero's text block, its bottom padding included: reports the
    /// height it needs (see HeroFit).
    func reportsHeroNeeds(_ id: String) -> some View { modifier(ReportsHeroNeeds(id: id)) }
}

#if os(iOS)
/// The search button over Home's and the Library's heroes: a 40 pt glass
/// circle, with a 44 pt target around it.
struct SearchButton: View {
    var body: some View {
        NavigationLink(value: LibraryRoute.search) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.cream)
                .frame(width: 40, height: 40)
                .glassBackground(in: Circle())
                .frame(width: LibraryMetrics.minTarget, height: LibraryMetrics.minTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableCardStyle())
        .accessibilityLabel("Search")
    }
}
#endif

/// A round or capsule control over art (search, a player's chip): the
/// system's thin glass, or with Reduce Transparency or Increase Contrast a
/// solid raised surface with a cream edge.
private struct GlassBackground<S: Shape>: ViewModifier {
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if reduceTransparency || Theme.increasedContrast {
            content
                .background(Color.inkRaised, in: shape)
                .overlay { shape.stroke(Color.cream.opacity(Theme.increasedContrast ? 0.7 : 0.25), lineWidth: 1) }
        } else {
            content.background(.ultraThinMaterial, in: shape)
        }
    }
}

extension View {
    /// Glass behind a control over art; solid under Reduce Transparency.
    func glassBackground<S: Shape>(in shape: S) -> some View {
        modifier(GlassBackground(shape: shape))
    }

    /// Room after a page's last content, so it clears the floating tab bar.
    @ViewBuilder
    func libraryBottomMargin() -> some View {
        #if os(iOS)
        contentMargins(.bottom, 32, for: .scrollContent)
        #else
        self
        #endif
    }
}

/// A title's art filling its frame: the backdrop, over the poster blurred
/// into its own colors (which is what shows without a backdrop, or while
/// it comes), over the title's tint.
struct BackdropArt: View {
    let backdrop: String?
    let poster: String?
    let title: String
    let client: ReeltineeClient

    var body: some View {
        ZStack {
            Color.tint(for: title)
            if let poster {
                ArtworkImage(path: poster, client: client, maxPixels: 300, placeholder: .clear)
                    .blur(radius: 40)
                    .scaleEffect(1.25)
                    .opacity(0.55)
            }
            if let backdrop {
                ArtworkImage(path: backdrop, client: client, maxPixels: 1920, placeholder: .clear)
            }
        }
        .clipped()
        .accessibilityHidden(true)
    }
}

/// A shelf's row: lazy on iPhone; on Apple TV built up front, so a press
/// down from above always finds a card to land on.
struct ShelfStack<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        #if os(tvOS)
        HStack(alignment: .top, spacing: LibraryMetrics.spacing) { content }
        #else
        LazyHStack(alignment: .top, spacing: LibraryMetrics.spacing) { content }
        #endif
    }
}

#if os(iOS)
/// The window's safe area, steadier than a GeometryReader's during a
/// navigation transition.
enum WindowInsets {
    @MainActor
    static func top(else fallback: CGFloat) -> CGFloat {
        var window: UIWindow?
        for scene in UIApplication.shared.connectedScenes {
            guard let scene = scene as? UIWindowScene else { continue }
            for w in scene.windows where w.isKeyWindow {
                window = w
            }
            if window == nil { window = scene.windows.first }
        }
        guard let window else { return fallback }
        // The reader may be lower than the window, never higher than it.
        return min(fallback, window.safeAreaInsets.top)
    }
}
#else
enum WindowInsets {
    static func top(else fallback: CGFloat) -> CGFloat { fallback }
}
#endif

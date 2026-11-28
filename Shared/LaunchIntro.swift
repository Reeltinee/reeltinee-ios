import SwiftUI

// The launch animation, "Showtime" (Branding/LAUNCH.md): on a cold launch
// the drive-in at dusk comes up out of the launch screen's colour, the
// marquee R's bulbs chase on until it glows, "eeltinee" writes itself in,
// the swoosh draws and the starburst twinkles; then the drive-in screen
// glows on, and opens to fill the display with the app's first screen.
// It never adds waiting: the logo is lit in under a second, and the
// screen opens as soon as that's done and Home has settled. If Home is
// slower it holds in a calm loop (a slow bulb chase, the star twinkling),
// and gives way after `longest` whatever happens. A tap (Select, Menu or
// Play/Pause on Apple TV) skips it; with Reduce Motion it's the lit logo
// and a crossfade. No sound. Not on a return to the app, nor after Sign
// Out: it belongs to the launch.
//
// Every logo element is the kit's (Branding/kit/logos/wordmark-*.svg):
// the marquee R from its geometry, the script and swoosh as cut-out
// layers on the lockup's own 754x245 canvas, so they line up exactly.

/// Tells the intro when Home's first load has settled.
@MainActor
final class LaunchGate: ObservableObject {
    static let shared = LaunchGate()
    @Published private(set) var homeSettled = false

    func settle() {
        if !homeSettled { homeSettled = true }
    }
}

struct LaunchIntro: View {
    /// Nothing behind the intro to wait for (signed out), or Home has settled.
    let ready: Bool
    let done: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()
    /// When the screen began opening into the app.
    @State private var handoff: Date?
    /// When a tap skipped it: a short fade instead.
    @State private var skipped: Date?
    /// `ready` as state: the running task reads this, not its first copy of `ready`.
    @State private var settled = false
    #if os(tvOS)
    @FocusState private var focused: Bool
    #endif

    /// The logo is lit and the screen on by then.
    static let ignite = 0.95
    /// The screen opening into the app.
    static let open = 0.45
    static let skipFade = 0.25
    static let plainFade = 0.25
    /// However slow Home is, the intro gives way after this long.
    static let longest = 6.0
    /// The launch screen's colour (LaunchInk): the first frame is exactly it.
    static let launchInk = Color(hex: 0x102B2D)

    var body: some View {
        surface
            .accessibilityElement()
            .accessibilityLabel("Reeltinee")
            .accessibilityAddTraits(.isImage)
            .accessibilityAction { skip() }
            .onChange(of: ready, initial: true) { _, now in settled = now }
            .task { await run() }
    }

    private var animation: some View {
        TimelineView(.animation(paused: reduceMotion && skipped == nil && handoff == nil)) { context in
            ShowtimeFrame(look: look(at: context.date), theme: Theme.current)
        }
        .ignoresSafeArea()
    }

    /// iPhone: a tap anywhere skips. Apple TV: the intro holds focus as a
    /// button, so Select skips (a focusable view's tap doesn't get Select),
    /// and so do Menu and Play/Pause.
    @ViewBuilder
    private var surface: some View {
        #if os(tvOS)
        Button(action: skip) { animation }
            .buttonStyle(Bare())
            .focused($focused)
            .onExitCommand { skip() }
            .onPlayPauseCommand { skip() }
            .onAppear { focused = true }
        #else
        animation
            .contentShape(Rectangle())
            .onTapGesture { skip() }
        #endif
    }

    /// No focus lift or highlight: the intro is drawn as it is.
    private struct Bare: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View { configuration.label }
    }

    // MARK: Timing

    private func look(at date: Date) -> ShowtimeLook {
        var s = ShowtimeLook()
        if reduceMotion {
            // Lit and still; it fades out when Home is ready.
            s.lit()
            if let end = skipped ?? handoff {
                s.whole = 1 - clamp(date.timeIntervalSince(end) / Self.plainFade)
            }
            return s
        }
        let t = date.timeIntervalSince(start)
        s.scene = clamp(t / 0.12)
        s.chase = clamp((t - 0.08) / 0.42)
        s.glow = Self.smooth(clamp((t - 0.35) / 0.25))
        s.script = Self.smooth(clamp((t - 0.3) / 0.4))
        s.swoosh = Self.smooth(clamp((t - 0.6) / 0.2))
        s.twinkle = clamp((t - 0.72) / 0.23)
        s.screen = Self.smooth(clamp((t - 0.75) / 0.2))
        if t > Self.ignite && handoff == nil && skipped == nil {
            // Waiting on Home: a slow chase, and the star twinkles now and then.
            let idle = t - Self.ignite
            s.idleStep = Int(idle / 0.45)
            s.twinkle = 1 + clamp((idle.truncatingRemainder(dividingBy: 2.2) - 1.6) / 0.3)
        }
        if let skipped {
            s.whole = 1 - clamp(date.timeIntervalSince(skipped) / Self.skipFade)
        } else if let handoff {
            let f = clamp(date.timeIntervalSince(handoff) / Self.open)
            s.through = clamp(f / 0.3)
            s.opening = Self.easeInOut(clamp((f - 0.15) / 0.85))
        }
        return s
    }

    private func run() async {
        if !reduceMotion {
            try? await Task.sleep(for: .seconds(Self.ignite))
        }
        while !settled && skipped == nil && Date().timeIntervalSince(start) < Self.longest {
            try? await Task.sleep(for: .milliseconds(50))
            if Task.isCancelled { return }
        }
        guard skipped == nil else { return }
        handoff = Date()
        try? await Task.sleep(for: .seconds(reduceMotion ? Self.plainFade : Self.open))
        if skipped == nil { done() }
    }

    private func skip() {
        // Already opening into the app, or skipped.
        guard skipped == nil, handoff == nil else { return }
        skipped = Date()
        Task {
            try? await Task.sleep(for: .seconds(reduceMotion ? Self.plainFade : Self.skipFade))
            done()
        }
    }

    private func clamp(_ v: Double) -> Double { min(max(v, 0), 1) }
    static func smooth(_ u: Double) -> Double { u * u * (3 - 2 * u) }
    static func easeInOut(_ u: Double) -> Double { u < 0.5 ? 4 * u * u * u : 1 - pow(-2 * u + 2, 3) / 2 }
}

/// Everything the intro draws at one moment, each 0...1.
struct ShowtimeLook {
    /// The scene up out of the launch colour.
    var scene = 0.0
    /// How far round the R the bulbs have lit.
    var chase = 0.0
    /// The R's warm glow.
    var glow = 0.0
    var script = 0.0
    var swoosh = 0.0
    /// The starburst's twinkle: 0 to 1 once, then again from 1 to 2 while waiting.
    var twinkle = 0.0
    /// The drive-in screen on.
    var screen = 0.0
    /// While waiting, the slow chase's step; nil until then.
    var idleStep: Int?
    /// The app showing through the screen, then the screen grown to fill the display.
    var through = 0.0
    var opening = 0.0
    var whole = 1.0

    mutating func lit() {
        scene = 1; chase = 1; glow = 1; script = 1; swoosh = 1; twinkle = 1; screen = 1
    }
}

// MARK: - Drawing

private struct ShowtimeFrame: View {
    let look: ShowtimeLook
    let theme: AppTheme

    private struct Scene {
        let sky: [UInt32]
        let band: UInt32
        let trees: UInt32
        let ground: UInt32
        let face: UInt32
    }

    private var colours: Scene {
        switch theme {
        case .midCenturyModern:
            Scene(sky: [0x102B2D, 0x0E5A5A, 0x0E7C7B], band: 0xE9774A, trees: 0x15484A, ground: 0x0B2022, face: 0xD94A3A)
        case .sunsetMatinee:
            Scene(sky: [0x201521, 0x3B1E47, 0x5A2A6C], band: 0xC54E30, trees: 0x36243D, ground: 0x170F18, face: 0xC54E30)
        }
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let layout = ShowtimeLayout(size: size, safeTop: geo.safeAreaInsets.top)
            let c = colours
            ZStack(alignment: .topLeading) {
                LaunchIntro.launchInk
                ZStack(alignment: .topLeading) {
                    sceneCanvas(layout, c)
                    screen(layout)
                    logo(layout, c)
                }
                .opacity(look.scene)
            }
            .frame(width: size.width, height: size.height)
            .mask {
                HoleShape(hole: openingRect(layout), corner: layout.screen.width * 0.02 * (1 - look.opening))
                    .fill(style: FillStyle(eoFill: true))
            }
            .opacity(look.whole)
        }
    }

    /// The screen's rectangle as it grows to fill the display.
    private func openingRect(_ l: ShowtimeLayout) -> CGRect {
        guard look.through > 0 else { return .zero }
        let r = l.screen, f = look.opening, full = CGRect(origin: .zero, size: l.size).insetBy(dx: -2, dy: -2)
        return CGRect(x: r.minX + (full.minX - r.minX) * f, y: r.minY + (full.minY - r.minY) * f,
                      width: r.width + (full.width - r.width) * f, height: r.height + (full.height - r.height) * f)
    }

    // Sky, stars, the sunset band, trees and cars: the sky stretches, the
    // trees and cars keep to the bottom edge.
    private func sceneCanvas(_ l: ShowtimeLayout, _ c: Scene) -> some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                Gradient(stops: [.init(color: Color(hex: c.sky[0]), location: 0),
                                 .init(color: Color(hex: c.sky[1]), location: 0.5),
                                 .init(color: Color(hex: c.sky[2]), location: 1)]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: l.horizon)))
            ctx.fill(Path(CGRect(x: 0, y: l.horizon, width: w, height: h - l.horizon)), with: .color(Color(hex: c.sky[2])))
            // The sunset band, low behind the trees.
            let bandTop = l.horizon - h * 0.2
            ctx.fill(Path(CGRect(x: 0, y: bandTop, width: w, height: l.horizon - bandTop + h * 0.04)), with: .linearGradient(
                Gradient(stops: [.init(color: Color(hex: c.band).opacity(0), location: 0),
                                 .init(color: Color(hex: c.band).opacity(0.85), location: 0.7),
                                 .init(color: Color(hex: 0xF6B347), location: 1)]),
                startPoint: CGPoint(x: 0, y: bandTop), endPoint: CGPoint(x: 0, y: l.horizon + h * 0.04)))
            for (i, star) in ShowtimeLayout.stars.enumerated() {
                let r = l.unit * (i % 3 == 0 ? 1.6 : 1.0)
                let twinkle = look.idleStep.map { ($0 + i) % 5 == 0 ? 1.0 : 0.55 } ?? 0.7
                ctx.fill(Path(ellipseIn: CGRect(x: star.x * w - r, y: star.y * l.horizon * 0.7 - r, width: r * 2, height: r * 2)),
                         with: .color(Color(hex: 0xF7E9DB).opacity(twinkle)))
            }
            // Tree line from the horizon down.
            var trees = Path()
            let step = max(l.unit * 34, 24)
            trees.move(to: CGPoint(x: 0, y: l.horizon + l.unit * 8))
            var x: CGFloat = 0
            var i = 0
            while x < w + step {
                trees.addQuadCurve(to: CGPoint(x: x + step / 2, y: l.horizon + l.unit * 6),
                                   control: CGPoint(x: x + step / 4, y: l.horizon - l.unit * (i % 2 == 0 ? 14 : 9)))
                trees.addQuadCurve(to: CGPoint(x: x + step, y: l.horizon + l.unit * 8),
                                   control: CGPoint(x: x + step * 0.75, y: l.horizon - l.unit * 6))
                x += step; i += 1
            }
            trees.addLine(to: CGPoint(x: w + step, y: h))
            trees.addLine(to: CGPoint(x: 0, y: h))
            trees.closeSubpath()
            ctx.fill(trees, with: .color(Color(hex: c.trees)))
            // Car roofs along the bottom.
            let s = l.unit * 1.4
            let ground = h - l.ground
            let count = max(Int(w / (s * 120)), 3)
            for k in 0..<count {
                let cx = (CGFloat(k) + 0.5) * w / CGFloat(count)
                var car = Path()
                car.move(to: CGPoint(x: cx - 40 * s, y: ground))
                car.addQuadCurve(to: CGPoint(x: cx - 22 * s, y: ground - 16 * s), control: CGPoint(x: cx - 36 * s, y: ground - 14 * s))
                car.addLine(to: CGPoint(x: cx - 12 * s, y: ground - 26 * s))
                car.addLine(to: CGPoint(x: cx + 14 * s, y: ground - 26 * s))
                car.addLine(to: CGPoint(x: cx + 26 * s, y: ground - 16 * s))
                car.addQuadCurve(to: CGPoint(x: cx + 40 * s, y: ground), control: CGPoint(x: cx + 40 * s, y: ground - 14 * s))
                car.closeSubpath()
                ctx.fill(car, with: .color(Color(hex: c.ground)))
            }
            ctx.fill(Path(CGRect(x: 0, y: ground, width: w, height: l.ground + 1)), with: .color(Color(hex: c.ground)))
        }
    }

    /// The blank screen on its post: dim, then glowing on as if the projector started.
    private func screen(_ l: ShowtimeLayout) -> some View {
        let r = l.screen
        let shape = RoundedRectangle(cornerRadius: r.width * 0.02, style: .continuous)
        return ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(Color(hex: theme == .midCenturyModern ? 0x15484A : 0x36243D))
                .frame(width: r.width * 0.05, height: l.horizon + l.unit * 10 - r.maxY)
                .offset(x: r.midX - r.width * 0.025, y: r.maxY)
            shape
                .fill(Color(hex: 0xF7E9DB).opacity((0.28 + 0.66 * look.screen) * (1 - look.through)))
                .frame(width: r.width, height: r.height)
                .shadow(color: Color(hex: 0xF7E9DB).opacity(0.55 * look.screen * (1 - look.through)), radius: r.width * 0.08)
                .offset(x: r.minX, y: r.minY)
        }
    }

    /// The lockup: the marquee R drawn from the kit's geometry, the script
    /// and swoosh as the kit's own layers, and the starburst.
    private func logo(_ l: ShowtimeLayout, _ c: Scene) -> some View {
        let frame = l.logo
        let k = frame.width / 754
        let suffix = theme == .midCenturyModern ? "" : "Sunset"
        return ZStack(alignment: .topLeading) {
            MarqueeR(scale: k, face: Color(hex: c.face), look: look)
                .offset(x: 5 * k, y: 5 * k)
            Image("LaunchScript" + suffix)
                .resizable()
                .frame(width: frame.width, height: frame.height)
                .mask(alignment: .leading) {
                    Rectangle().frame(width: frame.width * (0.28 + 0.72 * look.script))
                        .opacity(look.script > 0 ? 1 : 0)
                }
            Image("LaunchSwoosh" + suffix)
                .resizable()
                .frame(width: frame.width, height: frame.height)
                .mask(alignment: .leading) {
                    Rectangle().frame(width: frame.width * (0.28 + 0.72 * look.swoosh))
                        .opacity(look.swoosh > 0 ? 1 : 0)
                }
            twinkle(size: frame.height * 0.34)
                .position(x: frame.width * 0.97, y: frame.height * 0.08)
        }
        .frame(width: frame.width, height: frame.height, alignment: .topLeading)
        .offset(x: frame.minX, y: frame.minY)
    }

    private func twinkle(size: CGFloat) -> some View {
        // Once in, a quick swell and settle; again while waiting.
        let phase = look.twinkle > 1 ? look.twinkle - 1 : look.twinkle
        let swell = sin(phase * .pi)
        let scale = look.twinkle > 1 ? 1 + 0.25 * swell : phase * (1 + 0.3 * swell)
        return Starburst()
            .fill(Color(hex: 0xF6B347))
            .frame(width: size, height: size)
            .scaleEffect(scale)
            .rotationEffect(.degrees(12 * swell))
            .shadow(color: Color(hex: 0xF6B347).opacity(0.6 * swell), radius: size * 0.25)
    }
}

/// Where everything goes on this display. Portrait phone: the logo high,
/// the screen smaller. Landscape and Apple TV's 16:9: the scene runs wide.
private struct ShowtimeLayout {
    let size: CGSize
    let horizon: CGFloat
    let ground: CGFloat
    let screen: CGRect
    let logo: CGRect
    /// A length that scales with the display, for the scene's details.
    let unit: CGFloat

    static let stars: [CGPoint] = [
        CGPoint(x: 0.08, y: 0.12), CGPoint(x: 0.22, y: 0.32), CGPoint(x: 0.36, y: 0.08), CGPoint(x: 0.5, y: 0.22),
        CGPoint(x: 0.64, y: 0.06), CGPoint(x: 0.78, y: 0.3), CGPoint(x: 0.9, y: 0.14), CGPoint(x: 0.15, y: 0.55),
        CGPoint(x: 0.86, y: 0.52),
    ]

    init(size: CGSize, safeTop: CGFloat) {
        self.size = size
        let w = size.width, h = size.height
        let portrait = h > w
        unit = min(w, h) / 400
        horizon = h * (portrait ? 0.8 : 0.78)
        ground = h * 0.035
        // An upright iPad is wide as well as tall: the screen keeps to its height too.
        let sw = portrait ? min(w * 0.58, h * 0.4) : min(w * 0.34, h * 0.75)
        let sh = sw * 9 / 16
        screen = CGRect(x: (w - sw) / 2, y: horizon - sh - h * (portrait ? 0.1 : 0.12), width: sw, height: sh)
        let lw = portrait ? min(w * 0.8, 440) : min(w * 0.4, h * 1.1, 820)
        let lh = lw * 245 / 754
        let room = screen.minY - safeTop
        let ly = safeTop + max((room - lh) * (portrait ? 0.4 : 0.45), h * 0.04)
        logo = CGRect(x: (w - lw) / 2, y: ly, width: lw, height: lh)
    }
}

/// The marquee R (Branding/tools/brand.py R_PATH and R_BULBS, the kit's
/// own geometry) in its 240 box: coral face, cream rim, and the bulbs
/// lighting one after another round the letter.
private struct MarqueeR: View {
    let scale: CGFloat
    let face: Color
    let look: ShowtimeLook

    static let bulbs: [CGPoint] = [
        CGPoint(x: 65, y: 41), CGPoint(x: 94, y: 41), CGPoint(x: 123, y: 41), CGPoint(x: 151, y: 42),
        CGPoint(x: 177, y: 55), CGPoint(x: 183, y: 80), CGPoint(x: 169, y: 105), CGPoint(x: 144, y: 122),
        CGPoint(x: 111, y: 123), CGPoint(x: 76, y: 83), CGPoint(x: 68, y: 111), CGPoint(x: 59, y: 141),
        CGPoint(x: 50, y: 171), CGPoint(x: 42, y: 190), CGPoint(x: 139, y: 152), CGPoint(x: 155, y: 175),
        CGPoint(x: 170, y: 191),
    ]

    var body: some View {
        let cream = Color(hex: 0xF7E9DB)
        let warm = Color(hex: 0xFFD98A)
        ZStack(alignment: .topLeading) {
            RShape()
                .fill(face, style: FillStyle(eoFill: true))
                .overlay { RShape().stroke(cream, style: StrokeStyle(lineWidth: 7 * scale, lineJoin: .round)) }
                .frame(width: 240 * scale, height: 240 * scale)
                .shadow(color: Color(hex: 0xF6B347).opacity(0.55 * look.glow), radius: 18 * scale)
            ForEach(Self.bulbs.indices, id: \.self) { i in
                let on = bulb(i)
                Circle()
                    .fill(on > 0.5 ? warm : cream)
                    .opacity(0.3 + 0.7 * on)
                    .frame(width: 13 * scale, height: 13 * scale)
                    .shadow(color: warm.opacity(0.8 * on), radius: 6 * scale)
                    .position(x: Self.bulbs[i].x * scale, y: Self.bulbs[i].y * scale)
            }
        }
        .frame(width: 240 * scale, height: 240 * scale, alignment: .topLeading)
    }

    /// How lit bulb i is: lit in turn through the chase; while waiting,
    /// every third bulb a little brighter, stepping round.
    private func bulb(_ i: Int) -> Double {
        let n = Double(Self.bulbs.count)
        let at = Double(i) / n
        let on = min(max((look.chase - at) * n, 0), 1)
        if let step = look.idleStep {
            return (i + step) % 3 == 0 ? 1 : 0.7
        }
        return on
    }

    /// The R: "M52 20 H142 C192 20 214 48 205 84 C200 108 183 125 159 135
    /// L207 205 H150 L109 143 H91 L74 205 H22 L66 62 H39 Z M105 61 L93 105
    /// H129 C146 105 157 96 160 82 C163 69 154 61 138 61 Z" in a 240 box.
    struct RShape: Shape {
        func path(in rect: CGRect) -> Path {
            let k = min(rect.width, rect.height) / 240
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * k, y: rect.minY + y * k) }
            var path = Path()
            path.move(to: p(52, 20))
            path.addLine(to: p(142, 20))
            path.addCurve(to: p(205, 84), control1: p(192, 20), control2: p(214, 48))
            path.addCurve(to: p(159, 135), control1: p(200, 108), control2: p(183, 125))
            path.addLine(to: p(207, 205))
            path.addLine(to: p(150, 205))
            path.addLine(to: p(109, 143))
            path.addLine(to: p(91, 143))
            path.addLine(to: p(74, 205))
            path.addLine(to: p(22, 205))
            path.addLine(to: p(66, 62))
            path.addLine(to: p(39, 62))
            path.closeSubpath()
            path.move(to: p(105, 61))
            path.addLine(to: p(93, 105))
            path.addLine(to: p(129, 105))
            path.addCurve(to: p(160, 82), control1: p(146, 105), control2: p(157, 96))
            path.addCurve(to: p(138, 61), control1: p(163, 69), control2: p(154, 61))
            path.closeSubpath()
            return path
        }
    }
}

/// The display with a hole where the screen opens: the app shows through it.
private struct HoleShape: Shape {
    let hole: CGRect
    let corner: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        if !hole.isEmpty {
            path.addRoundedRect(in: hole, cornerSize: CGSize(width: corner, height: corner))
        }
        return path
    }
}

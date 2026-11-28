import SwiftUI

// Reeltinee's motifs (Branding/UI-MOTIF.md section 6). They go on
// onboarding, pairing, loading and empty states, one per screen; never over
// film art, inside the player, or on Home's shelves. All of them are
// decoration, hidden from VoiceOver, except the ticket's code.

// MARK: - Starburst

/// The kit's eight-ray sparkle (Branding/kit/artwork/starburst.svg): four
/// long rays, four short diagonals.
struct Starburst: Shape {
    func path(in rect: CGRect) -> Path {
        let r = min(rect.width, rect.height) / 2
        let c = CGPoint(x: rect.midX, y: rect.midY)
        var path = Path()
        for i in 0..<16 {
            let a = Double(i) * 22.5 * .pi / 180
            let rr = i % 4 == 0 ? r : i % 2 == 0 ? r * 0.47 : r * 0.09
            let p = CGPoint(x: c.x + rr * sin(a), y: c.y - rr * cos(a))
            if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        path.closeSubpath()
        return path
    }
}

/// A sparkle or two in `highlight`.
struct Sparkles: View {
    var size: CGFloat = 44

    var body: some View {
        ZStack(alignment: .topLeading) {
            Starburst().fill(Color.highlight)
                .frame(width: size, height: size)
                .offset(x: size * 0.5, y: size * 0.35)
            Starburst().fill(Color.highlight)
                .frame(width: size * 0.36, height: size * 0.36)
        }
        .frame(width: size * 1.5, height: size * 1.35, alignment: .topLeading)
        .accessibilityHidden(true)
    }
}

// MARK: - Marquee bulbs

/// The loading indicator: a row of marquee bulbs in `highlight`, every
/// third one lit, chasing at 300 ms a step. With Reduce Motion the row
/// stands still.
struct MarqueeBulbs: View {
    var count = 9
    #if os(tvOS)
    var bulb: CGFloat = 16
    #else
    var bulb: CGFloat = 9
    #endif
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.3)) { context in
            let step = reduceMotion ? 0 : Int(context.date.timeIntervalSinceReferenceDate / 0.3)
            HStack(spacing: bulb * 0.9) {
                ForEach(0..<count, id: \.self) { i in
                    Circle()
                        .fill(Color.highlight)
                        .frame(width: bulb, height: bulb)
                        .opacity((i + step) % 3 == 0 ? 1 : 0.3)
                        .shadow(color: Color.highlight.opacity((i + step) % 3 == 0 ? 0.7 : 0), radius: bulb * 0.5)
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Loading")
    }
}

// MARK: - Ticket stub

/// A ticket: rounded corners, a semicircle notch in each short side.
struct TicketShape: Shape {
    func path(in rect: CGRect) -> Path {
        let n = rect.height * 0.16
        let r = min(rect.height * 0.08, 10)
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + r), control: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY - n))
        p.addArc(center: CGPoint(x: rect.maxX, y: rect.midY), radius: n,
                 startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: true)
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - r, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - r), control: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.midY + n))
        p.addArc(center: CGPoint(x: rect.minX, y: rect.midY), radius: n,
                 startAngle: .degrees(90), endAngle: .degrees(-90), clockwise: true)
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        p.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        p.closeSubpath()
        return p
    }
}

/// A pairing code on a cream ticket stub: "ADMIT ONE" on the stub, the
/// code in Barlow Condensed Bold, tracked. The code stays a plain text
/// VoiceOver reads (character by character) and, on iPhone, can be selected.
struct TicketStub: View {
    let code: String

    #if os(tvOS)
    private let codeSize: CGFloat = 96
    private let stubWidth: CGFloat = 120
    #else
    private let codeSize: CGFloat = 50
    private let stubWidth: CGFloat = 64
    #endif

    var body: some View {
        HStack(spacing: 0) {
            Text(code)
                .font(.display(size: codeSize, .bold, relativeTo: .largeTitle))
                .tracking(codeSize * 0.08)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .foregroundStyle(Color(hex: 0x102B2D))
                .speechSpellsOutCharacters()
                #if os(iOS)
                .textSelection(.enabled)
                #endif
                .padding(.horizontal, codeSize * 0.45)
                .padding(.vertical, codeSize * 0.3)
                .frame(maxWidth: .infinity)
            Rectangle()
                .fill(.clear)
                .frame(width: 2)
                .overlay {
                    Line()
                        .stroke(Color(hex: 0x102B2D).opacity(0.45),
                                style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [2, 6]))
                }
                .padding(.vertical, 10)
                .accessibilityHidden(true)
            Text("ADMIT\nONE")
                .font(.display(size: codeSize * 0.3, .semibold, relativeTo: .caption))
                .tracking(codeSize * 0.04)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.6)
                .foregroundStyle(Color(hex: 0xA9362A))
                // Clear of the right-hand notch (TicketShape's, 16% of the height).
                .frame(width: stubWidth)
                .padding(.trailing, codeSize * 0.3)
                .accessibilityHidden(true)
        }
        .background(TicketShape().fill(Color(hex: 0xF7E9DB)))
        .fixedSize(horizontal: false, vertical: true)
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: rect.midX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            return p
        }
    }
}

// MARK: - Drive-in scenery

/// The drive-in at dusk: the sky, the sun going down, the screen on its
/// post, the tree line and cars, in the theme's colours. Decorative.
struct DriveInScenery: View {
    var sun = true

    private struct Colours {
        let sky: [UInt32]
        let deep: UInt32
        let screen: UInt32
    }

    private var colours: Colours {
        switch Theme.current {
        case .midCenturyModern:
            Colours(sky: [0x102B2D, 0x0E7C7B, 0xE9774A], deep: 0x15484A, screen: 0xF7E9DB)
        case .sunsetMatinee:
            Colours(sky: [0x201521, 0x5A2A6C, 0xC54E30], deep: 0x36243D, screen: 0xF6E8D6)
        }
    }

    var body: some View {
        let c = colours
        Canvas { ctx, size in
            let w = size.width, h = size.height
            ctx.fill(Path(CGRect(origin: .zero, size: size)),
                     with: .linearGradient(Gradient(stops: [
                        .init(color: Color(hex: c.sky[0]), location: 0),
                        .init(color: Color(hex: c.sky[1]), location: 0.6),
                        .init(color: Color(hex: c.sky[2]), location: 1),
                     ]), startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))
            let band = h * 0.58  // the scene sits in the lower part
            let top = h - band
            if sun {
                let r = band * 0.28
                ctx.fill(Path(ellipseIn: CGRect(x: w * 0.72 - r, y: top + band * 0.78 - r, width: r * 2, height: r * 2)),
                         with: .color(Color(hex: 0xF6B347)))
            }
            let sw = w * 0.36, sh = band * 0.42, sx = w * 0.18
            ctx.fill(Path(roundedRect: CGRect(x: sx, y: top + band * 0.22, width: sw, height: sh), cornerRadius: 4),
                     with: .color(Color(hex: c.screen).opacity(0.92)))
            ctx.fill(Path(CGRect(x: sx + sw * 0.47, y: top + band * 0.22 + sh, width: sw * 0.06, height: band * 0.2)),
                     with: .color(Color(hex: c.deep)))
            var trees = Path()
            trees.move(to: CGPoint(x: 0, y: top + band * 0.82))
            for i in 0..<13 {
                let x = (Double(i) + 0.5) * w / 12
                trees.addQuadCurve(to: CGPoint(x: x, y: top + band * 0.8),
                                   control: CGPoint(x: x - w / 48, y: top + band * (i % 2 == 1 ? 0.72 : 0.76)))
            }
            trees.addLine(to: CGPoint(x: w, y: h))
            trees.addLine(to: CGPoint(x: 0, y: h))
            trees.closeSubpath()
            ctx.fill(trees, with: .color(Color(hex: c.deep)))
            let s = max(band / 250, 0.6)
            for cx in [0.1, 0.32, 0.55, 0.8] {
                var car = Path()
                let x = w * cx, y = top + band * 0.93
                car.move(to: CGPoint(x: x - 40 * s, y: y))
                car.addQuadCurve(to: CGPoint(x: x - 22 * s, y: y - 16 * s), control: CGPoint(x: x - 36 * s, y: y - 14 * s))
                car.addLine(to: CGPoint(x: x - 12 * s, y: y - 26 * s))
                car.addLine(to: CGPoint(x: x + 14 * s, y: y - 26 * s))
                car.addLine(to: CGPoint(x: x + 26 * s, y: y - 16 * s))
                car.addQuadCurve(to: CGPoint(x: x + 40 * s, y: y), control: CGPoint(x: x + 40 * s, y: y - 14 * s))
                car.closeSubpath()
                ctx.fill(car, with: .color(Color.ink))
            }
            ctx.fill(Path(CGRect(x: 0, y: top + band * 0.93, width: w, height: band * 0.07 + 1)), with: .color(Color(hex: c.deep)))
        }
        .accessibilityHidden(true)
    }
}

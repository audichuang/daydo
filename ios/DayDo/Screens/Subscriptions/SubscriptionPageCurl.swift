import SwiftUI

/// Shows `sheet` as the page being turned: a picture of it is taken once, then only the picture bends.
struct SubscriptionCurlingSheet<Sheet: View>: View {
    @Environment(\.self) private var environment
    @State private var page: Image?

    var progress: CGFloat
    var cornerRadius: CGFloat
    var sheet: Sheet

    var body: some View {
        sheet
            .opacity(page == nil && progress == 0 ? 1 : 0)
            .overlay(alignment: .topLeading) {
                GeometryReader { geo in
                    let headroom = geo.size.height * 0.6
                    SubscriptionPageCurl(
                        progress: progress,
                        page: page,
                        cardSize: geo.size,
                        headroom: headroom,
                        cornerRadius: cornerRadius,
                        paperBack: Palette.paperBack,
                        shade: Palette.paperCurlShade
                    )
                    .offset(x: -SubscriptionPageCurl.sideRoom, y: -headroom)
                    .onAppear { page = picture(size: geo.size) }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func picture(size: CGSize) -> Image? {
        let renderer = ImageRenderer(content: sheet.frame(width: size.width).environment(\.self, environment))
        renderer.scale = environment.displayScale
        return renderer.uiImage.map(Image.init(uiImage:))
    }
}

/// Rolls a picture of the month sheet up over the rings (`progress` 0 = flat, 1 = gone).
///
/// The sheet wraps around a cylinder whose axis is a slightly tilted fold line travelling from the bottom
/// edge to the rings. It is drawn as thin bands, each with its own affine transform, so the printed month
/// bends with the paper. No Metal shader: `.metal` files need an extra Xcode component on every build machine.
struct SubscriptionPageCurl: View, @MainActor Animatable {
    var progress: CGFloat
    var page: Image?
    var cardSize: CGSize
    /// Space above the card that the sheet may roll into.
    var headroom: CGFloat
    var cornerRadius: CGFloat
    var paperBack: Color
    var shade: Color

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    private static let bands = 20

    private static func smoothstep(_ from: CGFloat, _ to: CGFloat, _ x: CGFloat) -> CGFloat {
        let t = min(max((x - from) / (to - from), 0), 1)
        return t * t * (3 - 2 * t)
    }

    var body: some View {
        Canvas { context, _ in
            guard let page, progress < 0.999 else { return }
            draw(page, in: context)
        }
        .frame(width: cardSize.width + 2 * Self.sideRoom, height: cardSize.height + headroom)
    }

    /// Lifted paper is nearer the eye and so slightly wider than the card.
    static let sideRoom: CGFloat = 16

    private func draw(_ page: Image, in base: GraphicsContext) {
        let w = cardSize.width, h = cardSize.height
        let card = CGRect(x: 0, y: 0, width: w, height: h)
        let sheet = Path(roundedRect: card, cornerRadius: cornerRadius, style: .continuous)

        // Travel ends at 0.8; the rest drops the roll behind the rings.
        let travel = min(progress / 0.8, 1)
        let drop = Self.smoothstep(0.6, 1, progress)
        let radius = h * (0.08 + 0.14 * Self.smoothstep(0.1, 0.75, progress))
        let tilt = -0.085 * (1 - Self.smoothstep(0.35, 0.8, progress))
        let start = h + abs(tan(-0.085)) * w / 2
        let foldY = start + (-radius - start) * travel

        var context = base
        context.translateBy(x: Self.sideRoom, y: headroom)
        // Falling behind the rings: squash towards the top edge of the card.
        context.scaleBy(x: 1, y: 1 - drop)

        // Fold frame: u runs along the fold, v away from it towards the bottom of the sheet.
        let toFold = CGAffineTransform(translationX: -w / 2, y: -foldY)
            .concatenating(CGAffineTransform(rotationAngle: -tilt))
        let fromFold = toFold.inverted()
        let far = w + h

        func band(_ v0: CGFloat, _ v1: CGFloat) -> Path {
            Path(CGRect(x: -far, y: min(v0, v1), width: 2 * far, height: abs(v1 - v0))).applying(fromFold)
        }
        /// Maps the paper between arc lengths `s0...s1` onto `d0...d1`, widened by its height.
        func bend(_ s0: CGFloat, _ s1: CGFloat, _ d0: CGFloat, _ d1: CGFloat, height: CGFloat) -> CGAffineTransform {
            let m = (d1 - d0) / (s1 - s0)
            let widen = 1 + 0.10 * height / h
            return toFold
                .concatenating(CGAffineTransform(a: widen, b: 0, c: 0, d: m, tx: 0, ty: d0 - s0 * m))
                .concatenating(fromFold)
        }

        // Paper that has not lifted yet.
        var flat = context
        flat.clip(to: band(-far, 0.5))
        flat.draw(page, in: card)

        // Length of paper past the fold, measured at its longest corner.
        let past = max(0, [CGPoint(x: 0, y: h), CGPoint(x: w, y: h)].map { $0.applying(toFold).y }.max() ?? 0)
        guard past > 0 else { return }
        let reach = past < radius * .pi / 2 ? radius * sin(past / radius) : radius

        var shadow = context
        shadow.clip(to: sheet)
        let shadowLength = 14 + radius * 0.9
        let shadowRect = Path(CGRect(x: -far, y: reach * 0.5, width: 2 * far, height: reach * 0.5 + shadowLength))
        shadow.concatenate(fromFold)
        shadow.fill(shadowRect, with: .linearGradient(
            Gradient(colors: [shade.opacity(0.34 * min(1, past / radius)), shade.opacity(0)]),
            startPoint: CGPoint(x: 0, y: reach * 0.7), endPoint: CGPoint(x: 0, y: reach + shadowLength)
        ))

        let quarter = radius * .pi / 2
        // Printed side bending up, then the blank back coming over the top.
        for i in 0..<(2 * Self.bands) {
            let s0 = quarter * CGFloat(i) / CGFloat(Self.bands)
            let s1 = quarter * CGFloat(i + 1) / CGFloat(Self.bands)
            guard s0 < past else { break }
            let d0 = radius * sin(s0 / radius), d1 = radius * sin(s1 / radius)
            let lift = radius * (1 - cos((s0 + s1) / 2 / radius))
            let facing = abs(cos((s0 + s1) / 2 / radius))
            var strip = context
            strip.clip(to: band(d0 - (d1 > d0 ? 0.5 : -0.5), d1 + (d1 > d0 ? 0.5 : -0.5)))
            strip.concatenate(bend(s0, s1, d0, d1, height: lift))
            if i < Self.bands {
                strip.draw(page, in: card)
                strip.fill(sheet, with: .color(shade.opacity(0.22 * (1 - facing))))
            } else {
                strip.fill(sheet, with: .color(paperBack))
                strip.fill(sheet, with: .color(shade.opacity(0.42 * pow(1 - facing, 1.3))))
            }
        }

        // The rest of the back lies flat on top of the roll, darkening a little towards its free edge.
        let half = radius * .pi
        if past > half {
            var back = context
            back.clip(to: band(0.5, -(past - half)))
            back.concatenate(bend(half, past, 0, -(past - half), height: 2 * radius))
            back.fill(sheet, with: .color(paperBack))
            back.fill(sheet, with: .linearGradient(
                Gradient(colors: [shade.opacity(0), shade.opacity(0.14)]),
                startPoint: CGPoint(x: 0, y: half).applying(fromFold), endPoint: CGPoint(x: 0, y: past).applying(fromFold)
            ))
        }
    }
}

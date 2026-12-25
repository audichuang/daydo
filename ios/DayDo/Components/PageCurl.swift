import SwiftUI

/// A picture of a page rolling up over its top edge (`progress` 0 = flat, 1 = gone).
///
/// The sheet wraps around a cylinder whose axis is a slightly tilted fold line. It is drawn as thin bands,
/// each with its own affine transform, so the printed side bends with the paper. No Metal shader: `.metal`
/// files need an extra Xcode component on every build machine.
struct PageCurl: View, @MainActor Animatable {
    /// Drawn as two layers so a binding (wire rings) can sit on the page and still go under the paper's back.
    enum Layer { case print, back }

    var layer: Layer
    var progress: CGFloat
    var page: Image
    var pageSize: CGSize
    /// Space above the page that the sheet may roll into.
    var headroom: CGFloat
    var cornerRadius: CGFloat
    var paperBack: Color
    var shade: Color

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    /// Lifted paper is nearer the eye and so slightly wider than the page.
    static func sideRoom(for size: CGSize) -> CGFloat { size.width * 0.05 }
    /// The most of its own height a sheet reaches above the page.
    static let headroomRatio: CGFloat = 0.62

    /// A smooth curve through measured points.
    private struct Track {
        let points: [(t: CGFloat, value: CGFloat)]

        func callAsFunction(_ t: CGFloat) -> CGFloat {
            guard let first = points.first, let last = points.last, t > first.t else { return points.first?.value ?? 0 }
            guard t < last.t else { return last.value }
            let i = points.lastIndex { $0.t <= t } ?? 0
            let (a, b) = (points[i], points[i + 1])
            let span = b.t - a.t
            let u = (t - a.t) / span
            let (m0, m1) = (slope(i) * span, slope(i + 1) * span)
            let (u2, u3) = (u * u, u * u * u)
            return (2 * u3 - 3 * u2 + 1) * a.value + (u3 - 2 * u2 + u) * m0 + (3 * u2 - 2 * u3) * b.value + (u3 - u2) * m1
        }

        /// Zero at turning points, so the curve never overshoots what was measured.
        private func slope(_ i: Int) -> CGFloat {
            guard i > 0, i < points.count - 1 else { return 0 }
            let before = (points[i].value - points[i - 1].value) / (points[i].t - points[i - 1].t)
            let after = (points[i + 1].value - points[i].value) / (points[i + 1].t - points[i].t)
            return before * after <= 0 ? 0 : 2 * before * after / (before + after)
        }
    }

    // Measured off a film of a real-looking desk calendar; lengths are fractions of the page height.
    /// How much of the page below has come into view.
    private static let revealed = Track(points: [
        (0, 0), (0.085, 0.08), (0.17, 0.27), (0.255, 0.43), (0.30, 0.50), (0.383, 0.62),
        (0.468, 0.72), (0.617, 0.88), (0.70, 0.96), (0.77, 1),
    ])
    /// A wide bend first, so the print curves before any of the blank back shows.
    private static let radius = Track(points: [(0, 0.46), (0.17, 0.45), (0.255, 0.36), (0.383, 0.35), (0.468, 0.33), (0.617, 0.29)])
    private static let tiltDegrees = Track(points: [
        (0, -2.5), (0.085, -4.6), (0.17, -5.8), (0.255, -4), (0.383, -2.6), (0.468, -2.1), (0.66, -2.1), (0.77, 0),
    ])
    /// Nothing is left to see from here on, or an easing turn would leave a thin line standing at the top.
    private static let gone: CGFloat = 0.97
    /// The lower edge stays at the binding while the rest falls behind it.
    private static let dropped = Track(points: [(0.68, 0), (0.77, 0.26), (0.85, 0.56), (0.92, 0.88), (gone, 1)])

    var body: some View {
        let side = Self.sideRoom(for: pageSize)
        Canvas { context, _ in
            guard progress > 0 || layer == .print, progress < Self.gone else { return }
            context.translateBy(x: side, y: headroom)
            draw(page, in: context)
        }
        .frame(width: pageSize.width + 2 * side, height: pageSize.height + headroom)
    }

    private func draw(_ page: Image, in base: GraphicsContext) {
        let w = pageSize.width, h = pageSize.height
        let card = CGRect(x: 0, y: 0, width: w, height: h)
        let sheet = Path(roundedRect: card, cornerRadius: cornerRadius, style: .continuous)

        let radius = h * Self.radius(progress)
        let quarter = radius * .pi / 2, half = radius * .pi
        let drop = Self.dropped(progress)
        let angle = Angle.degrees(Self.tiltDegrees(progress)).radians
        let foldY = h - Self.lifted(revealed: h * Self.revealed(progress), radius: radius)

        // Fold frame: v runs away from the fold line towards the bottom of the sheet.
        let toFold = CGAffineTransform(translationX: -w / 2, y: -foldY).concatenating(CGAffineTransform(rotationAngle: -angle))
        let fromFold = toFold.inverted()
        let far = w + 2 * h

        // Paper past the fold, measured at its longest corner.
        let past = max(0, [CGPoint(x: 0, y: h), CGPoint(x: w, y: h)].map { $0.applying(toFold).y }.max() ?? 0)

        var context = base
        context.scaleBy(x: 1, y: 1 - drop)

        func band(_ v0: CGFloat, _ v1: CGFloat) -> Path {
            Path(CGRect(x: -far, y: min(v0, v1), width: 2 * far, height: abs(v1 - v0))).applying(fromFold)
        }
        /// Maps the paper between arc lengths `s0...s1` onto `d0...d1`, widened by its height.
        func bend(_ s0: CGFloat, _ s1: CGFloat, _ d0: CGFloat, _ d1: CGFloat, height: CGFloat) -> CGAffineTransform {
            let m = (d1 - d0) / (s1 - s0)
            let widen = 1 + 0.09 * height / h
            return toFold
                .concatenating(CGAffineTransform(a: widen, b: 0, c: 0, d: m, tx: 0, ty: d0 - s0 * m))
                .concatenating(fromFold)
        }
        /// Draws the roll strip by strip between two arc lengths. `paint` gets a tint whose strength follows how
        /// squarely the paper faces the eye (0...1), graded within the strip so no steps show.
        typealias Tint = (Color, (CGFloat) -> CGFloat) -> GraphicsContext.Shading
        func strips(from: CGFloat, to: CGFloat, paint: (inout GraphicsContext, Tint) -> Void) {
            let count = 28
            for i in 0..<count {
                let s0 = from + (to - from) * CGFloat(i) / CGFloat(count)
                let s1 = from + (to - from) * CGFloat(i + 1) / CGFloat(count)
                guard s0 < past else { return }
                let d0 = radius * sin(s0 / radius), d1 = radius * sin(s1 / radius)
                let middle = (s0 + s1) / 2 / radius
                let overlap: CGFloat = d1 > d0 ? 0.5 : -0.5
                var strip = context
                strip.clip(to: band(d0 - overlap, d1 + overlap))
                strip.concatenate(bend(s0, s1, d0, d1, height: radius * (1 - cos(middle))))
                paint(&strip) { color, strength in
                    .linearGradient(
                        Gradient(colors: [s0, s1].map { color.opacity(strength(abs(cos($0 / radius)))) }),
                        startPoint: CGPoint(x: 0, y: s0).applying(fromFold), endPoint: CGPoint(x: 0, y: s1).applying(fromFold)
                    )
                }
            }
        }

        switch layer {
        case .print:
            var flat = context
            flat.clip(to: band(-far, 0.5))
            flat.draw(page, in: card)
            guard past > 0 else { return }

            // The roll's shadow on the page below, deepest right under its lower edge.
            let edge = past < quarter ? radius * sin(past / radius) : radius
            let lift = min(1, past / quarter)
            let reach = h * 0.19 * lift, depth = lift * (1 - drop)
            var shadow = context
            shadow.clip(to: sheet)
            shadow.concatenate(fromFold)
            shadow.fill(
                Path(CGRect(x: -far, y: edge * 0.6, width: 2 * far, height: edge * 0.4 + reach)),
                with: .linearGradient(
                    Gradient(colors: [shade.opacity(0.26 * depth), shade.opacity(0.09 * depth), shade.opacity(0)]),
                    startPoint: CGPoint(x: 0, y: edge * 0.9), endPoint: CGPoint(x: 0, y: edge + reach)
                )
            )
            strips(from: 0, to: quarter) { strip, tint in
                strip.draw(page, in: card)
                // Raised paper catches light, or a dark page would lift without an edge to see.
                strip.fill(sheet, with: tint(paperBack) { 0.5 * (1 - $0) })
                strip.fill(sheet, with: tint(shade) { 0.2 * pow(1 - $0, 1.6) })
            }

        case .back:
            guard past > quarter else { return }
            // Light falls from above; as the sheet goes over the binding its far edge turns away instead.
            let light = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [shade.opacity(0.10 * (1 - drop)), shade.opacity(0.20 * drop)]),
                startPoint: CGPoint(x: 0, y: quarter).applying(fromFold), endPoint: CGPoint(x: 0, y: past).applying(fromFold)
            )
            strips(from: quarter, to: half) { strip, tint in
                strip.fill(sheet, with: .color(paperBack))
                strip.fill(sheet, with: tint(shade) { 0.34 * (1 - 0.75 * drop) * pow(1 - $0, 1.25) })
                strip.fill(sheet, with: light)
            }
            if past > half {
                var rest = context
                rest.clip(to: band(0.5, -(past - half) - 1))
                rest.concatenate(bend(half, past, 0, -(past - half), height: 2 * radius))
                rest.fill(sheet, with: .color(paperBack))
                rest.fill(sheet, with: light)
            }
        }
    }

    /// Length of paper that has left the page once its lower edge has cleared `revealed` of it.
    private static func lifted(revealed: CGFloat, radius: CGFloat) -> CGFloat {
        // Past a quarter turn the lower edge is the side of the roll itself.
        guard revealed < radius * (.pi / 2 - 1) else { return revealed + radius }
        var low: CGFloat = 0, high = CGFloat.pi / 2
        for _ in 0..<20 {
            let x = (low + high) / 2
            if x - sin(x) < revealed / radius { low = x } else { high = x }
        }
        return radius * low
    }
}

import Observation
import SwiftUI
import DayDoCore

/// Drives a month page turn: buttons play it, a finger holds it, and rapid taps restart it instead of queuing.
@MainActor
@Observable
final class MonthPageTurn {
    private let duration: Double
    private(set) var isAnimating = false
    private(set) var isDragging = false
    /// Progress of the curling sheet: 0 = flat, 1 = rolled completely over the top rings.
    var progress: CGFloat = 0
    /// Month shown flat underneath while a curl is active.
    var underMonth: LocalDay?
    /// Month shown on the curling sheet while a curl is active.
    var curlingMonth: LocalDay?
    /// True when stepping forward (old sheet curls up 0 -> 1); false for backward (new sheet unrolls 1 -> 0).
    var isForward = true
    var transitionId: UInt64 = 0
    var hapticTrigger = 0

    /// How far a finger had gone before the page took hold; left out, or the page would jump that far at once.
    private var slop: CGFloat = 0
    private var token: UInt64 = 0
    private var revealTask: Task<Void, Never>?
    private var settleTask: Task<Void, Never>?
    private var finishTask: Task<Void, Never>?

    init(duration: Double) {
        self.duration = duration
    }

    func cancel() {
        token &+= 1
        cancelTasks()
        isAnimating = false
        isDragging = false
        progress = 0
        underMonth = nil
        curlingMonth = nil
    }

    private func cancelTasks() {
        revealTask?.cancel()
        settleTask?.cancel()
        finishTask?.cancel()
    }

    /// `onReveal` fires once the page below is in full view, `onLand` as the sheet disappears.
    func navigate(
        from currentMonth: LocalDay,
        to targetMonth: LocalDay,
        reduceMotion: Bool,
        onCommitMonth: @MainActor (LocalDay) -> Void,
        onReveal: @escaping @MainActor (LocalDay) -> Void = { _ in },
        onLand: @escaping @MainActor (LocalDay) -> Void = { _ in }
    ) {
        guard targetMonth != currentMonth else { return }
        hapticTrigger += 1

        if reduceMotion {
            cancel()
            withAnimation(Motion.pageCurlReduced) {
                onCommitMonth(targetMonth)
                onReveal(targetMonth)
                onLand(targetMonth)
            }
            return
        }

        begin(from: currentMonth, to: targetMonth)
        onCommitMonth(targetMonth)

        // Start the curl on the next run-loop tick so SwiftUI commits the initial progress value first.
        let activeToken = token
        Task { @MainActor [weak self] in
            await Task.yield()
            guard let self, self.token == activeToken else { return }
            self.settle(to: self.isForward ? 1 : 0, landingOn: targetMonth, onReveal: onReveal, onLand: onLand)
        }
    }

    /// Lifts the sheet for a finger to hold; `drag` moves it and `release` lets go.
    func beginDrag(from currentMonth: LocalDay, to targetMonth: LocalDay) {
        begin(from: currentMonth, to: targetMonth)
        isDragging = true
    }

    /// Follows a finger `dx` from where it went down. Crossing back over that point turns the other way.
    func drag(by dx: CGFloat, from month: LocalDay, isRegular: Bool) {
        guard dx != 0 else { return }
        if !isDragging { slop = abs(dx) }
        if !isDragging || isForward != (dx < 0) {
            beginDrag(from: month, to: month.adding(months: dx < 0 ? 1 : -1).firstOfMonth)
        }
        drag(covered(dx, isRegular: isRegular) - slop / Self.reach(isRegular))
    }

    /// How much of a whole turn a sideways movement covers; negative against the turn's direction.
    func covered(_ dx: CGFloat, isRegular: Bool) -> CGFloat {
        (isForward ? -dx : dx) / Self.reach(isRegular)
    }

    /// Sideways distance that turns a whole page.
    private static func reach(_ isRegular: Bool) -> CGFloat { isRegular ? 420 : 280 }

    /// `fraction` is how much of the turn the finger has covered, 0...1.
    func drag(_ fraction: CGFloat) {
        guard isDragging else { return }
        let f = min(max(fraction, 0), 1)
        progress = isForward ? f : 1 - f
    }

    /// `speed` is the finger's, in whole turns per second along the turn's direction; the page carries it on.
    func release(
        complete: Bool,
        speed: CGFloat = 0,
        onCommitMonth: @MainActor (LocalDay) -> Void,
        onReveal: @escaping @MainActor (LocalDay) -> Void = { _ in },
        onLand: @escaping @MainActor (LocalDay) -> Void = { _ in }
    ) {
        guard isDragging, let underMonth, let curlingMonth else { return }
        isDragging = false
        let origin = isForward ? curlingMonth : underMonth
        let target = isForward ? underMonth : curlingMonth
        if complete {
            hapticTrigger += 1
            onCommitMonth(target)
        }
        settle(
            to: isForward == complete ? 1 : 0,
            speed: complete ? speed : -speed,
            landingOn: complete ? target : origin,
            onReveal: onReveal,
            onLand: onLand
        )
    }

    private func begin(from currentMonth: LocalDay, to targetMonth: LocalDay) {
        token &+= 1
        cancelTasks()
        isDragging = false
        isForward = targetMonth > currentMonth
        transitionId &+= 1
        underMonth = isForward ? targetMonth : currentMonth
        curlingMonth = isForward ? currentMonth : targetMonth
        progress = isForward ? 0 : 1
        isAnimating = true
    }

    /// `speed` towards `end` when a finger lets go; nil when a button plays the whole turn.
    private func settle(
        to end: CGFloat,
        speed: CGFloat? = nil,
        landingOn month: LocalDay,
        onReveal: @escaping @MainActor (LocalDay) -> Void,
        onLand: @escaping @MainActor (LocalDay) -> Void
    ) {
        // Less paper left to turn takes less time, but never a snap.
        let left = abs(end - progress)
        // None left takes none: the days stay untappable until the turn ends.
        let duration = self.duration * (speed == nil ? 1 : left.squareRoot())
        if left > 0 {
            let animation = speed.map { Motion.pageCurlRelease(duration: duration, speed: $0 / left) }
            withAnimation(animation ?? Motion.pageCurlRun(duration: duration)) {
                progress = end
            }
        }
        revealTask = after(duration * 0.7) { _ in
            withAnimation(Motion.count(false)) { onReveal(month) }
        }
        settleTask = after(duration * 0.94) { _ in
            withAnimation(Motion.count(false)) { onLand(month) }
        }
        finishTask = after(speed == nil ? duration + 0.04 : duration * 1.15) { turn in
            turn.isAnimating = false
            turn.underMonth = nil
            turn.curlingMonth = nil
            turn.progress = 0
        }
    }

    private func after(_ seconds: Double, _ action: @escaping @MainActor (MonthPageTurn) -> Void) -> Task<Void, Never> {
        let activeToken = token
        return Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled, self.token == activeToken else { return }
            action(self)
        }
    }
}

/// Stacks the two pages of a turn at the height of the taller one, so a short month still covers a long one.
struct PageStack: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(proposal) }
        return CGSize(width: sizes.map(\.width).max() ?? 0, height: sizes.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for page in subviews {
            page.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
        }
    }
}

/// Plain storage: scrolling must not redraw the screen that reads it.
final class ScrollOffset {
    var y: CGFloat = 0
}

/// Shows `sheet` as the page being turned: a picture of it is taken once, then only the picture bends.
/// `binding` is what holds the pages (wire rings); the paper's back passes over it, then falls behind it.
struct CurlingSheet<Sheet: View, Binding: View>: View {
    @Environment(\.self) private var environment
    @State private var page: UIImage?

    /// Read here, not by the screen, so a drag redraws the paper and nothing else.
    var turn: MonthPageTurn
    var cornerRadius: CGFloat
    /// Part of the page scrolled out of sight under a header; the print stays hidden there.
    var hiddenTop: CGFloat = 0
    /// Fills the page below a short month.
    var paper: Color = .clear
    var sheet: Sheet
    @ViewBuilder var binding: Binding

    var body: some View {
        let progress = turn.progress
        // Only the picture goes on screen: building the page as live views as well makes the turn start with a stall.
        Color.clear
            .frame(minHeight: page?.size.height)
            .overlay(alignment: .topLeading) {
                GeometryReader { geo in
                    ZStack(alignment: .topLeading) {
                        if let page {
                            let size = CGSize(width: geo.size.width, height: page.size.height)
                            curl(.print, page, progress: progress, size: size)
                                .mask(alignment: .top) {
                                    Rectangle()
                                        .padding(.top, hiddenTop)
                                        .padding(.horizontal, -PageCurl.sideRoom(for: size))
                                        .padding(.bottom, -size.height)
                                }
                            binding.frame(width: size.width)
                            curl(.back, page, progress: progress, size: size)
                            binding.frame(width: size.width)
                                .modifier(ShownPastBinding(progress: progress))
                        }
                    }
                    .onAppear { page = picture(size: geo.size) }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func curl(_ layer: PageCurl.Layer, _ page: UIImage, progress: CGFloat, size: CGSize) -> some View {
        let headroom = size.height * PageCurl.headroomRatio
        return PageCurl(
            layer: layer,
            progress: progress,
            page: Image(uiImage: page),
            pageSize: size,
            headroom: headroom,
            cornerRadius: cornerRadius,
            paperBack: Palette.paperBack,
            shade: Palette.paperCurlShade
        )
        .offset(x: -PageCurl.sideRoom(for: size), y: -headroom)
    }

    private func picture(size: CGSize) -> UIImage? {
        let renderer = ImageRenderer(
            content: sheet
                .frame(width: size.width)
                .frame(minHeight: size.height, alignment: .top)
                .background(paper)
                .environment(\.self, environment)
        )
        renderer.scale = environment.displayScale
        return renderer.uiImage
    }
}

/// Shows the binding in front again once the paper has gone over it. Animatable, so it follows the paper
/// and not the value the turn is heading for.
private struct ShownPastBinding: ViewModifier, @MainActor Animatable {
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content.opacity(progress > 0.8 ? 1 : 0)
    }
}

extension CurlingSheet where Binding == EmptyView {
    init(turn: MonthPageTurn, cornerRadius: CGFloat, hiddenTop: CGFloat = 0, paper: Color, sheet: Sheet) {
        self.init(turn: turn, cornerRadius: cornerRadius, hiddenTop: hiddenTop, paper: paper, sheet: sheet) { EmptyView() }
    }
}

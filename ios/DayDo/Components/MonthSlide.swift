import DayDoCore
import Observation
import SwiftUI

/// Slides neighbouring months past each other under a finger, so their events can be read on the way.
/// One running position, in months, is animated: a new swipe or tap picks the motion up where it is.
@MainActor
@Observable
final class MonthSlide {
    /// Months on screen while something moves; nil at rest, when only the shown month is built.
    private(set) var pages: ClosedRange<Int>?
    private(set) var position: CGFloat = 0
    private(set) var isDragging = false
    /// The way the finger is taking the page: 1 to the next month, -1 to the previous.
    private(set) var heading = 0

    /// The month laid out at rest position while the row moves. Fixed until everything rests, so only the row
    /// has a moving offset: pages moving on their own overlap when one joins mid-way.
    private(set) var anchor = 0

    @ObservationIgnored var width: CGFloat = 1
    /// Where the row is drawn right now; `position` is already where it will end.
    @ObservationIgnored var drawn: CGFloat = 0
    private var origin = 0
    private var grabbed: CGFloat = 0
    /// How far a finger had gone before it took hold; left out, or the page would jump that far at once.
    private var slop: CGFloat = 0
    private var token: UInt64 = 0

    var isMoving: Bool { pages != nil }

    static func index(_ month: LocalDay) -> Int { month.year * 12 + month.month - 1 }
    static func month(_ index: Int) -> LocalDay { LocalDay(year: index / 12, month: index % 12 + 1, day: 1) }

    func cancel() {
        token &+= 1
        pages = nil
        isDragging = false
    }

    func drag(by dx: CGFloat, from month: LocalDay) {
        if !isDragging {
            // Mid-slide the finger takes the row from where it is seen, not from where it was heading.
            grabbed = isMoving ? drawn : CGFloat(Self.index(month))
            begin(at: month)
            isDragging = true
            slop = dx
        }
        let moved = min(max((slop - dx) / max(width, 1), -1), 1)
        heading = (moved == 0 ? -dx : moved) > 0 ? 1 : -1
        include(origin + heading)
        // Never past the month this swipe can come to rest on.
        position = min(max(grabbed + moved, min(grabbed, CGFloat(origin - 1))), max(grabbed, CGFloat(origin + 1)))
        include(Int(position.rounded(.down)))
        include(Int(position.rounded(.up)))
    }

    /// Lets go: `month` is where to rest, `vx` the finger's speed in points per second.
    func release(to month: LocalDay, vx: CGFloat) {
        guard isDragging else { return }
        isDragging = false
        settle(at: Self.index(month), speed: -vx / max(width, 1))
    }

    /// Plays the slide for a button; the caller has already changed the month.
    func step(from month: LocalDay, to target: LocalDay) {
        let wasMoving = isMoving
        begin(at: month)
        include(Self.index(target))
        guard !wasMoving else { return settle(at: Self.index(target), speed: 0) }
        // The row has to be drawn at rest once with the new month in it, or it jumps instead of sliding.
        let active = token
        Task {
            await Task.yield()
            if token == active { settle(at: Self.index(target), speed: 0) }
        }
    }

    private func begin(at month: LocalDay) {
        token &+= 1
        isDragging = false
        origin = Self.index(month)
        if isMoving {
            // Months already gone by drop out, however many swipes follow each other.
            pages = Int(drawn.rounded(.down))...Int(drawn.rounded(.up))
        } else {
            anchor = origin
            position = CGFloat(origin)
            drawn = position
        }
        include(origin)
    }

    private func include(_ index: Int) {
        let now = pages ?? index...index
        guard pages == nil || !now.contains(index) else { return }
        pages = min(now.lowerBound, index)...max(now.upperBound, index)
    }

    private func settle(at index: Int, speed: CGFloat) {
        token &+= 1
        let active = token
        let left = CGFloat(index) - position
        guard left != 0 else {
            pages = nil
            return
        }
        withAnimation(Motion.carryOn(duration: 0.4, speed: speed / left), completionCriteria: .removed) {
            position = CGFloat(index)
        } completion: {
            if self.token == active { self.pages = nil }
        }
    }
}

/// Moves the row of months. Reads the position here so a drag moves the row without redrawing it.
struct MonthSlideOffset: ViewModifier {
    var slide: MonthSlide

    func body(content: Content) -> some View {
        content.modifier(DrawnOffset(slide: slide, position: slide.isMoving ? slide.position : CGFloat(slide.anchor)))
    }

    /// Animatable, so it sees every position on the way and can tell a finger where to take over.
    private struct DrawnOffset: ViewModifier, @MainActor Animatable {
        var slide: MonthSlide
        var position: CGFloat
        var animatableData: CGFloat {
            get { position }
            set { position = newValue }
        }

        func body(content: Content) -> some View {
            slide.drawn = position
            let away = slide.isMoving ? CGFloat(slide.anchor) - position : 0
            return content.visualEffect { row, proxy in row.offset(x: away * proxy.size.width) }
        }
    }
}

/// Lays months side by side, `MonthPlace` widths from the shown one, at the height of the tallest.
struct MonthRow: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(proposal) }
        return CGSize(width: sizes.map(\.width).max() ?? 0, height: sizes.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for page in subviews {
            let x = bounds.minX + CGFloat(page[MonthPlace.self]) * bounds.width
            page.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(bounds.size))
        }
    }
}

struct MonthPlace: LayoutValueKey {
    static let defaultValue = 0
}

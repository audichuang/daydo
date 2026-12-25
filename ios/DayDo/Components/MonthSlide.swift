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
    private var origin = 0
    /// How far a finger had gone before it took hold; left out, or the page would jump that far at once.
    private var slop: CGFloat = 0
    private var caughtMoving = false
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
            caughtMoving = isMoving
            begin(at: month)
            isDragging = true
            slop = dx
        }
        let moved = min(max((slop - dx) / max(width, 1), -1), 1)
        heading = (moved == 0 ? -dx : moved) > 0 ? 1 : -1
        include(origin + heading)
        withAnimation(caughtMoving ? Motion.monthCatch : nil) {
            position = CGFloat(origin) + moved
        }
    }

    /// Lets go: `month` is where to rest, `vx` the finger's speed in points per second.
    func release(to month: LocalDay, vx: CGFloat) {
        guard isDragging else { return }
        isDragging = false
        settle(at: Self.index(month), speed: -vx / max(width, 1))
    }

    /// Plays the slide for a button; the caller has already changed the month.
    func step(from month: LocalDay, to target: LocalDay) {
        begin(at: month)
        include(Self.index(target))
        settle(at: Self.index(target), speed: 0)
    }

    private func begin(at month: LocalDay) {
        token &+= 1
        isDragging = false
        origin = Self.index(month)
        if !isMoving {
            anchor = origin
            position = CGFloat(origin)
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
        withAnimation(Motion.monthSettle(speed: speed / left), completionCriteria: .removed) {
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
        let away = slide.isMoving ? CGFloat(slide.anchor) - slide.position : 0
        content.visualEffect { row, proxy in row.offset(x: away * proxy.size.width) }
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

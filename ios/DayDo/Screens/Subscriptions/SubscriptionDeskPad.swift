import Observation
import SwiftUI
import UIKit
import DayDoCore

/// Drives the page-curl animation cleanly without queuing long transitions on rapid taps.
@MainActor
@Observable
final class SubscriptionPadCurlState {
    var isAnimating = false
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

    private var token: UInt64 = 0
    private var settleTask: Task<Void, Never>?
    private var finishTask: Task<Void, Never>?

    func cancel() {
        token &+= 1
        settleTask?.cancel()
        settleTask = nil
        finishTask?.cancel()
        finishTask = nil
        isAnimating = false
        isDragging = false
        progress = 0
        underMonth = nil
        curlingMonth = nil
    }

    func navigate(
        from currentMonth: LocalDay,
        to targetMonth: LocalDay,
        reduceMotion: Bool,
        onCommitMonth: @escaping @MainActor (LocalDay) -> Void,
        onLand: @escaping @MainActor (LocalDay) -> Void
    ) {
        guard targetMonth != currentMonth else { return }
        hapticTrigger += 1

        if reduceMotion {
            cancel()
            withAnimation(Motion.pageCurl(true)) {
                onCommitMonth(targetMonth)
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
            self.settle(to: self.isForward ? 1 : 0, landingOn: targetMonth, onLand: onLand)
        }
    }

    /// Lifts the sheet for a finger to hold; `drag` moves it and `release` lets go.
    func beginDrag(from currentMonth: LocalDay, to targetMonth: LocalDay) {
        begin(from: currentMonth, to: targetMonth)
        isDragging = true
    }

    /// `fraction` is how much of the turn the finger has covered, 0...1.
    func drag(_ fraction: CGFloat) {
        guard isDragging else { return }
        let f = min(max(fraction, 0), 1)
        progress = isForward ? f : 1 - f
    }

    func release(
        complete: Bool,
        onCommitMonth: @MainActor (LocalDay) -> Void,
        onLand: @escaping @MainActor (LocalDay) -> Void
    ) {
        guard isDragging, let underMonth, let curlingMonth else { return }
        isDragging = false
        let origin = isForward ? curlingMonth : underMonth
        let target = isForward ? underMonth : curlingMonth
        if complete {
            hapticTrigger += 1
            onCommitMonth(target)
        }
        settle(to: isForward == complete ? 1 : 0, landingOn: complete ? target : origin, onLand: onLand)
    }

    private func begin(from currentMonth: LocalDay, to targetMonth: LocalDay) {
        token &+= 1
        settleTask?.cancel()
        finishTask?.cancel()
        isDragging = false
        isForward = targetMonth > currentMonth
        transitionId &+= 1
        underMonth = isForward ? targetMonth : currentMonth
        curlingMonth = isForward ? currentMonth : targetMonth
        progress = isForward ? 0 : 1
        isAnimating = true
    }

    private func settle(to end: CGFloat, landingOn month: LocalDay, onLand: @escaping @MainActor (LocalDay) -> Void) {
        let activeToken = token
        // Less paper left to turn takes less time, but never a snap.
        let share = max(0.35, abs(end - progress))
        let duration = Motion.pageCurlDuration * share
        withAnimation(Motion.pageCurl(false).speed(1 / share)) {
            progress = end
        }

        // Land the hero amount and upcoming list as the sheet clears the rings (~76% of the curl).
        settleTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(duration * 0.76))
            guard let self, !Task.isCancelled, self.token == activeToken else { return }
            withAnimation(Motion.count(false)) {
                onLand(month)
            }
        }

        finishTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(duration + 0.04))
            guard let self, !Task.isCancelled, self.token == activeToken else { return }
            self.isAnimating = false
            self.underMonth = nil
            self.curlingMonth = nil
            self.progress = 0
        }
    }
}

/// Paper desk pad calendar with metallic wire rings across the top edge, peeking sheet edges below,
/// tilted service icons with day/billed badges, and page-curl month transitions.
struct SubscriptionDeskPad: View {
    @Environment(\.isRegularWindow) private var isRegular
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.textScale) private var textScale

    var shownMonth: LocalDay
    var today: LocalDay
    var tasks: [TodoTask]
    var selectedDay: LocalDay?
    var curlState: SubscriptionPadCurlState
    var onSelectDay: (LocalDay) -> Void
    var onStepMonth: (Int) -> Void
    /// A dragged page was let go; true when it should go over.
    var onReleaseTurn: (Bool) -> Void
    var onJumpToday: () -> Void

    private enum DragRole { case turn, ignored }
    @State private var dragRole: DragRole?
    @GestureState private var isTouching = false

    private static let ringProtrusion: CGFloat = 12
    private static let topInset = ringProtrusion + 4
    private static let padSpaceName = "subscriptionPad"

    private var ringCount: Int { isRegular ? 18 : 14 }
    private var padRadius: CGFloat { SubscriptionMetrics.padCornerRadius }
    private var effectiveScale: CGFloat { min(textScale, 1.15) }

    var body: some View {
        let baseMonth = curlState.isAnimating ? (curlState.underMonth ?? shownMonth) : shownMonth

        ZStack(alignment: .top) {
            // Peeking stacked paper edges underneath the desk pad.
            stackedPaperEdges
                .padding(.top, Self.topInset)

            // Stationary base sheet (always visible; reveals next month underneath during forward curl).
            sheetCard(for: baseMonth)
                // With reduced motion a new month is a new sheet, so the change fades instead of curling.
                .id(reduceMotion ? baseMonth : nil)
                .transition(.opacity)
                .padding(.top, Self.topInset)
                .overlay(alignment: .top) {
                    wireRingsBar
                        .padding(.top, Self.topInset - Self.ringProtrusion)
                        .allowsHitTesting(false)
                }

            if curlState.isAnimating, let curlingMonth = curlState.curlingMonth {
                SubscriptionCurlingSheet(progress: curlState.progress, cornerRadius: padRadius, sheet: sheetCard(for: curlingMonth))
                    .padding(.top, Self.topInset)
                    .id(curlState.transitionId)
            }
        }
        .coordinateSpace(name: Self.padSpaceName)
        .simultaneousGesture(turnGesture)
        .onChange(of: isTouching) { _, touching in
            // The system can take a drag away without `onEnded`; let the page fall back.
            guard !touching else { return }
            dragRole = nil
            if curlState.isDragging { onReleaseTurn(false) }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: curlState.hapticTrigger)
    }

    /// Swipe distance that turns a whole page.
    private var turnDistance: CGFloat { isRegular ? 420 : 280 }

    private var turnGesture: some Gesture {
        DragGesture(minimumDistance: 26, coordinateSpace: .named(Self.padSpaceName))
            .updating($isTouching) { _, touching, _ in touching = true }
            .onChanged { value in
                let dx = value.translation.width
                if dragRole == nil {
                    // Decided once per touch, so scrolling the page never lifts the paper halfway through.
                    let sideways = abs(dx) > abs(value.translation.height) * 1.4
                    dragRole = sideways && !reduceMotion ? .turn : .ignored
                    if dragRole == .turn {
                        curlState.beginDrag(
                            from: shownMonth,
                            to: shownMonth.adding(months: dx < 0 ? 1 : -1).firstOfMonth
                        )
                    }
                }
                curlState.drag(covered(dx))
            }
            .onEnded { value in
                if curlState.isDragging {
                    onReleaseTurn(covered(value.translation.width) > 0.3 || covered(value.predictedEndTranslation.width) > 0.6)
                } else if reduceMotion {
                    let dx = value.translation.width
                    guard abs(dx) > 42, abs(dx) > abs(value.translation.height) * 1.4 else { return }
                    onStepMonth(dx < 0 ? 1 : -1)
                }
            }
    }

    private func covered(_ dx: CGFloat) -> CGFloat {
        (curlState.isForward ? -dx : dx) / turnDistance
    }

    private var stackedPaperEdges: some View {
        ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: padRadius, style: .continuous)
                .fill(Palette.paperStackBack)
                .overlay(
                    RoundedRectangle(cornerRadius: padRadius, style: .continuous)
                        .strokeBorder(Palette.paperEdgeBorder, lineWidth: 0.75)
                )
                .padding(.horizontal, 18)
                .offset(y: 9)

            RoundedRectangle(cornerRadius: padRadius, style: .continuous)
                .fill(Palette.paperStackMid)
                .overlay(
                    RoundedRectangle(cornerRadius: padRadius, style: .continuous)
                        .strokeBorder(Palette.paperEdgeBorder, lineWidth: 0.75)
                )
                .padding(.horizontal, 9)
                .offset(y: 4.5)
        }
    }

    /// Metallic spiral/wire rings anchored in punched holes across the top edge of the desk pad.
    private var wireRingsBar: some View {
        HStack(spacing: 0) {
            ForEach(0..<ringCount, id: \.self) { _ in
                wireRingUnit
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, isRegular ? 24 : 16)
        .accessibilityHidden(true)
    }

    private var wireRingUnit: some View {
        ZStack(alignment: .top) {
            // Punched circular hole in the paper card.
            Circle()
                .fill(Palette.paperPunchHole)
                .frame(width: 8, height: 8)
                .overlay(
                    Circle()
                        .strokeBorder(Palette.paperPunchRim.opacity(0.6), lineWidth: 0.5)
                )
                .offset(y: Self.ringProtrusion + 7)

            // Twin metallic wire loop arching up out of the punch hole.
            Capsule()
                .fill(
                    LinearGradient(
                        stops: [
                            .init(color: Palette.paperRingMetalDark, location: 0.0),
                            .init(color: Palette.paperRingMetalLight, location: 0.32),
                            .init(color: Palette.paperRingMetalMid, location: 0.72),
                            .init(color: Palette.paperRingMetalDark, location: 1.0),
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(width: 4.5, height: Self.ringProtrusion + 11)
                .shadow(color: Palette.paperShadow, radius: 1.5, x: 0.5, y: 1.5)
        }
        .frame(height: Self.ringProtrusion + 16, alignment: .top)
    }

    private func sheetCard(for month: LocalDay) -> some View {
        let summary = SubscriptionSchedule.monthSummary(tasks: tasks, month: month, today: today)
        let byDay = Dictionary(grouping: summary.occurrences, by: \.billingDay)
        let days = MonthLayout.gridDays(for: month)
        let weekRows = max(5, days.count / 7)
        let rowHeight: CGFloat = isRegular ? 72 : 42
        let rowSpacing: CGFloat = isRegular ? 6 : 3
        let gridMinHeight = rowHeight * CGFloat(weekRows) + rowSpacing * CGFloat(weekRows - 1)

        return VStack(spacing: isRegular ? 12 : 6) {
            // Breathing room below punched ring holes.
            Spacer().frame(height: isRegular ? 14 : 10)

            // Month title (bold) + lighter year, and right-aligned navigation controls.
            HStack(spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(month.month)月")
                        .txt(isRegular ? 22 : 17, .bold)
                        .foregroundStyle(Palette.text)
                    Text(String(month.year))
                        .txt(isRegular ? 22 : 17, .regular)
                        .monospacedDigit()
                        .foregroundStyle(Palette.textTertiary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("subscriptions.monthTitle")

                Spacer(minLength: 4)

                if month.firstOfMonth != today.firstOfMonth {
                    Button {
                        onJumpToday()
                    } label: {
                        Text("今天")
                            .txt(12, .semibold)
                            .foregroundStyle(Palette.textSecondary)
                            .padding(.horizontal, 10)
                            .frame(height: Platform.isMac ? 26 : 30)
                            .background(Capsule().fill(Palette.control))
                    }
                    .buttonStyle(.press)
                    .hoverEffect(.highlight)
                    .accessibilityIdentifier("subscriptions.today")
                }

                HStack(spacing: 4) {
                    navChevron(systemName: "chevron.left", label: "上個月", id: "subscriptions.prevMonth") {
                        onStepMonth(-1)
                    }
                    navChevron(systemName: "chevron.right", label: "下個月", id: "subscriptions.nextMonth") {
                        onStepMonth(1)
                    }
                }
            }
            .padding(.horizontal, isRegular ? 20 : 14)

            // Weekday row following the app's Sunday-first calendar.
            HStack(spacing: 0) {
                ForEach(LocalDay.weekdaySymbols, id: \.self) { symbol in
                    Text(symbol)
                        .txt(11, .medium)
                        .foregroundStyle(Palette.textTertiary)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, isRegular ? 12 : 8)

            // Calendar grid.
            VStack(spacing: rowSpacing) {
                ForEach(0..<(days.count / 7), id: \.self) { week in
                    HStack(spacing: isRegular ? 4 : 2) {
                        ForEach(days[(week * 7)..<(week * 7 + 7)], id: \.self) { day in
                            let inMonth = day.month == month.month
                            dayCell(
                                day: day,
                                inMonth: inMonth,
                                occurrences: inMonth ? (byDay[day] ?? []) : [],
                                cellHeight: rowHeight
                            )
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            .frame(minHeight: gridMinHeight, alignment: .top)
            // Mid-turn the days underneath belong to the month being left.
            .allowsHitTesting(!curlState.isAnimating)
            .accessibilityHidden(curlState.isAnimating)
            .padding(.horizontal, isRegular ? 12 : 8)
            .padding(.bottom, isRegular ? 18 : 12)
        }
        .background(
            RoundedRectangle(cornerRadius: padRadius, style: .continuous)
                .fill(Palette.paperCard)
        )
        .overlay(
            RoundedRectangle(cornerRadius: padRadius, style: .continuous)
                .strokeBorder(Palette.paperEdgeBorder, lineWidth: 0.75)
        )
        .shadow(color: Palette.paperShadow, radius: 14, y: 6)
    }

    private func navChevron(
        systemName: String,
        label: String,
        id: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Palette.textSecondary)
                .frame(width: Platform.isMac ? 28 : 34, height: Platform.isMac ? 28 : 34)
                .background(Circle().fill(Palette.control.opacity(0.65)))
                .contentShape(Circle())
        }
        .buttonStyle(.press)
        .hoverEffect(.highlight)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    @ViewBuilder
    private func dayCell(
        day: LocalDay,
        inMonth: Bool,
        occurrences: [SubscriptionOccurrence],
        cellHeight: CGFloat
    ) -> some View {
        let isToday = day == today
        let isSelected = selectedDay == day && !occurrences.isEmpty
        if !occurrences.isEmpty {
            Button {
                onSelectDay(day)
            } label: {
                chargeDayVisual(
                    day: day,
                    occurrences: occurrences,
                    isToday: isToday,
                    isSelected: isSelected
                )
                .frame(maxWidth: .infinity)
                .frame(height: cellHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
            .accessibilityLabel(
                SubscriptionSchedule.dayCellAccessibilityLabel(
                    day: day,
                    occurrences: occurrences,
                    isToday: isToday
                )
            )
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityIdentifier("sub.day.\(day.description)")
        } else {
            ZStack {
                if isToday && inMonth {
                    Circle()
                        .fill(Palette.subscriptionTodayFill)
                        .frame(width: isRegular ? 34 : 30, height: isRegular ? 34 : 30)
                    Text("\(day.day)")
                        .font(.system(size: (isRegular ? 15 : 14) * effectiveScale, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(Palette.subscriptionTodayText)
                } else {
                    Text("\(day.day)")
                        .font(.system(size: (isRegular ? 15 : 14) * effectiveScale, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(inMonth ? Palette.textDay : Palette.textDisabled)
                        .opacity(inMonth ? 1 : 0.42)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: cellHeight)
            .accessibilityLabel("\(day.month)月\(day.day)日" + (isToday ? "，今天" : ""))
            .accessibilityIdentifier("sub.day.\(day.description)")
        }
    }

    private func chargeDayVisual(
        day: LocalDay,
        occurrences: [SubscriptionOccurrence],
        isToday: Bool,
        isSelected: Bool
    ) -> some View {
        let primary = occurrences[0]
        let extraCount = occurrences.count - 1
        let iconSize = isRegular ? SubscriptionMetrics.padIconRegular : SubscriptionMetrics.padIconPhone
        let tilt = SubscriptionSchedule.stableTiltDegrees(for: primary.task.id)
        let allBilled = occurrences.allSatisfy(\.isBilled)

        return VStack(spacing: isRegular ? 3 : 0) {
            ZStack(alignment: .bottomTrailing) {
                // Overlapped secondary icon peeking out behind when multiple charges share a day.
                if extraCount > 0, let second = occurrences.dropFirst().first {
                    let secondTilt = SubscriptionSchedule.stableTiltDegrees(for: second.task.id)
                    SubscriptionIconView(
                        icon: second.subscription.icon,
                        title: second.task.title,
                        size: iconSize * 0.86,
                        shadow: true
                    )
                    .rotationEffect(.degrees(secondTilt == tilt ? -tilt : secondTilt))
                    .offset(x: -5, y: -3)
                    .opacity(0.85)
                }

                // Primary tilted service icon.
                SubscriptionIconView(
                    icon: primary.subscription.icon,
                    title: primary.task.title,
                    size: iconSize,
                    shadow: true
                )
                .overlay {
                    if isToday {
                        RoundedRectangle(
                            cornerRadius: (iconSize * SubscriptionMetrics.iconCornerRatio).rounded(),
                            style: .continuous
                        )
                        .strokeBorder(Palette.subscriptionTodayFill, lineWidth: 2)
                    }
                }
                .rotationEffect(.degrees(tilt))
                .opacity(allBilled && !isSelected ? 0.72 : 1)

                // +N stacked badge at top-right when multiple subscriptions share the same day.
                if extraCount > 0 {
                    Text("+\(extraCount)")
                        .font(.system(size: SubscriptionMetrics.stackCountFontSize, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(Palette.subscriptionTodayText)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Palette.subscriptionTodayFill))
                        .offset(x: 6, y: -(iconSize - 8))
                }

                // Paper-coloured lower-right badge holding the day number (and green check once billed;
                // filled today circle when today also has a charge so both stay unmistakable).
                HStack(spacing: 1.5) {
                    if allBilled {
                        Image(systemName: "checkmark")
                            .font(.system(size: SubscriptionMetrics.dayBadgeCheckSize, weight: .bold))
                            .foregroundStyle(Palette.subscriptionBilled)
                    }
                    Text("\(day.day)")
                        .font(.system(
                            size: isRegular ? SubscriptionMetrics.dayBadgeFontRegular : SubscriptionMetrics.dayBadgeFontPhone,
                            weight: .bold
                        ))
                        .monospacedDigit()
                        .foregroundStyle(isToday ? Palette.subscriptionTodayText : Palette.text)
                }
                .padding(.horizontal, allBilled ? 4 : 4.5)
                .padding(.vertical, 1.5)
                .background(
                    Capsule().fill(isToday ? Palette.subscriptionTodayFill : Palette.paperCard)
                )
                .overlay(
                    Capsule().strokeBorder(
                        isToday ? Palette.paperCard : Palette.paperEdgeBorder,
                        lineWidth: isToday ? 1.5 : 0.75
                    )
                )
                .shadow(color: Palette.subscriptionBadgeShadow, radius: 1.5, y: 1)
                .offset(x: 5, y: 4)
            }
            .scaleEffect(isSelected && !reduceMotion ? 1.12 : 1.0)
            .background {
                if isSelected && reduceMotion {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.control).padding(-4)
                }
            }
            .animation(Motion.subscriptionPop(reduceMotion), value: isSelected)

            // On iPad/Mac, show the service name right below the icon where the larger cell allows.
            if isRegular {
                Text(extraCount > 0 ? "\(primary.task.title) 等" : primary.task.title)
                    .txt(11, isSelected ? .semibold : .regular)
                    .foregroundStyle(isSelected ? Palette.text : Palette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.top, 2)
            }
        }
    }
}

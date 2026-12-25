import Observation
import SwiftUI
import UIKit
import DayDoCore

/// Drives the GPU page-curl animation cleanly without queuing long transitions on rapid taps.
@MainActor
@Observable
final class SubscriptionPadCurlState {
    var isAnimating = false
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
        token &+= 1
        let activeToken = token
        settleTask?.cancel()
        finishTask?.cancel()
        hapticTrigger += 1

        if reduceMotion {
            isAnimating = false
            underMonth = nil
            curlingMonth = nil
            progress = 0
            withAnimation(Motion.pageCurl(true)) {
                onCommitMonth(targetMonth)
                onLand(targetMonth)
            }
            return
        }

        let forward = targetMonth > currentMonth
        isForward = forward
        transitionId &+= 1
        if forward {
            underMonth = targetMonth
            curlingMonth = currentMonth
            progress = 0
        } else {
            underMonth = currentMonth
            curlingMonth = targetMonth
            progress = 1
        }
        isAnimating = true
        onCommitMonth(targetMonth)

        // Start the GPU curl on the next run-loop tick so SwiftUI commits the initial progress value first.
        Task { @MainActor [weak self] in
            await Task.yield()
            guard let self, self.token == activeToken else { return }
            withAnimation(Motion.pageCurl(false)) {
                self.progress = forward ? 1 : 0
            }
        }

        // Land the hero amount and upcoming list as the sheet clears the rings (~76% of the curl).
        let settleDelay = Duration.milliseconds(Int((Motion.pageCurlDuration * 0.76 * 1000).rounded()))
        settleTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: settleDelay)
            guard let self, !Task.isCancelled, self.token == activeToken else { return }
            withAnimation(Motion.count(false)) {
                onLand(targetMonth)
            }
        }

        let finishDelay = Duration.milliseconds(Int(((Motion.pageCurlDuration + 0.04) * 1000).rounded()))
        finishTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: finishDelay)
            guard let self, !Task.isCancelled, self.token == activeToken else { return }
            self.isAnimating = false
            self.underMonth = nil
            self.curlingMonth = nil
            self.progress = 0
        }
    }
}

/// Animatable GPU-composited cylindrical page-curl modifier that rolls the sheet upward
/// from its bottom edge over the top wire rings (`progress` 0 -> 1) or unrolls downward (1 -> 0).
/// Built in pure SwiftUI (no MetalToolchain dependency) so it runs smoothly on iOS and Mac Catalyst.
private struct SubscriptionPageCurlModifier: ViewModifier, @MainActor Animatable {
    var progress: CGFloat
    var topPad: CGFloat
    var cornerRadius: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    private static func smoothstep(_ edge0: CGFloat, _ edge1: CGFloat, _ x: CGFloat) -> CGFloat {
        let t = min(max((x - edge0) / max(0.0001, edge1 - edge0), 0), 1)
        return t * t * (3 - 2 * t)
    }

    func body(content: Content) -> some View {
        let p = min(max(progress, 0), 1)
        let sweep = min(max(p / 0.78, 0), 1)
        let grow = Self.smoothstep(0.0, 0.14, p)
        let exitFade = 1 - Self.smoothstep(0.76, 1.0, p)

        content
            .mask {
                GeometryReader { geo in
                    let cardH = max(1, geo.size.height - topPad)
                    let foldY = topPad + cardH * (1 - sweep)
                    let maxRollH = min(cardH * 0.26, max(topPad * 0.96, 44))
                    let rollH = maxRollH * grow * (0.62 + 0.38 * exitFade)
                    let exitLift = Self.smoothstep(0.76, 1.0, p) * (topPad * 0.28)
                    let rollBottomY = foldY - exitLift
                    let visibleHeight = max(0, rollBottomY - rollH * 0.25 - topPad)
                    Rectangle()
                        .frame(width: geo.size.width + 12, height: visibleHeight)
                        .offset(x: -6, y: topPad)
                        .opacity(Double(exitFade))
                }
            }
            .overlay {
                if p > 0.001 && p < 0.999 {
                    GeometryReader { geo in
                        let w = geo.size.width
                        let cardH = max(1, geo.size.height - topPad)
                        let foldY = topPad + cardH * (1 - sweep)
                        let maxRollH = min(cardH * 0.26, max(topPad * 0.96, 44))
                        let rollH = maxRollH * grow * (0.62 + 0.38 * exitFade)
                        let exitLift = Self.smoothstep(0.76, 1.0, p) * (topPad * 0.28)
                        let rollBottomY = foldY - exitLift
                        let rollTopY = rollBottomY - rollH
                        let flareW = w * (1 + 0.014 * grow)
                        let rollRadius = min(cornerRadius * 0.4, max(4, rollH * 0.32))
                        let shadowH = max(16, rollH * 0.60)
                        let clampedShadowH = min(shadowH, max(0, topPad + cardH - rollBottomY))

                        ZStack(alignment: .top) {
                            // Cast shadow below the curled roll onto the revealed sheet underneath.
                            if clampedShadowH > 0.5 {
                                LinearGradient(
                                    colors: [Palette.paperCurlCastShadow, Palette.paperCurlCastShadow.opacity(0)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                                .frame(width: w - 4, height: clampedShadowH)
                                .offset(y: rollBottomY)
                                .opacity(Double(grow * exitFade))
                            }

                            // Shaded cylindrical blank paper back rolling up over the rings.
                            if rollH > 1 {
                                RoundedRectangle(cornerRadius: rollRadius, style: .continuous)
                                    .fill(
                                        LinearGradient(
                                            stops: [
                                                .init(color: Palette.paperCurlRim, location: 0.0),
                                                .init(color: Palette.paperBack, location: 0.16),
                                                .init(color: Palette.paperCurlHighlight, location: 0.42),
                                                .init(color: Palette.paperBack, location: 0.78),
                                                .init(color: Palette.paperCurlCrease, location: 1.0),
                                            ],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: rollRadius, style: .continuous)
                                            .strokeBorder(Palette.paperCurlRim.opacity(0.65), lineWidth: 0.75)
                                    )
                                    .frame(width: flareW, height: rollH)
                                    .shadow(color: Palette.paperCurlCastShadow, radius: 8, y: 4)
                                    .offset(x: (w - flareW) * 0.5, y: rollTopY)
                                    .opacity(Double(exitFade))
                            }
                        }
                        .frame(width: w, height: geo.size.height, alignment: .topLeading)
                    }
                    .allowsHitTesting(false)
                }
            }
    }
}

/// Paper desk pad calendar with metallic wire rings across the top edge, peeking sheet edges below,
/// tilted service icons with day/billed badges, and GPU page-curl month transitions.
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
    var onJumpToday: () -> Void

    private static let topHeadroom: CGFloat = 68
    private static let ringProtrusion: CGFloat = 12
    private static let padSpaceName = "subscriptionPad"

    private var ringCount: Int { isRegular ? 18 : 14 }
    private var padRadius: CGFloat { SubscriptionMetrics.padCornerRadius }
    private var effectiveScale: CGFloat { min(textScale, 1.15) }

    var body: some View {
        let baseMonth = curlState.isAnimating ? (curlState.underMonth ?? shownMonth) : shownMonth

        ZStack(alignment: .top) {
            // Peeking stacked paper edges underneath the desk pad.
            stackedPaperEdges
                .padding(.top, Self.topHeadroom)

            // Stationary base sheet (always visible; reveals next month underneath during forward curl).
            sheetCard(for: baseMonth, interactive: true)
                .padding(.top, Self.topHeadroom)
                .overlay(alignment: .top) {
                    wireRingsBar
                        .padding(.top, Self.topHeadroom - Self.ringProtrusion)
                        .allowsHitTesting(false)
                }

            // Curling overlay sheet with transparent headroom above the rings so the cylinder rolls over them.
            if curlState.isAnimating, let curlingMonth = curlState.curlingMonth {
                sheetCard(for: curlingMonth, interactive: false)
                    .padding(.top, Self.topHeadroom)
                    .modifier(
                        SubscriptionPageCurlModifier(
                            progress: curlState.progress,
                            topPad: Self.topHeadroom,
                            cornerRadius: padRadius
                        )
                    )
                    .id(curlState.transitionId)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        // Pull back the transparent curl headroom so layout spacing stays natural while allowing
        // the rolled cylinder to sweep up over the top edge visually.
        .padding(.top, -(Self.topHeadroom - Self.ringProtrusion - 4))
        .coordinateSpace(name: Self.padSpaceName)
        .simultaneousGesture(
            DragGesture(minimumDistance: 26, coordinateSpace: .named(Self.padSpaceName))
                .onEnded { value in
                    let dx = value.translation.width
                    let dy = value.translation.height
                    guard abs(dx) > 42, abs(dx) > abs(dy) * 1.4 else { return }
                    onStepMonth(dx < 0 ? 1 : -1)
                }
        )
        .sensoryFeedback(.impact(weight: .light), trigger: curlState.hapticTrigger)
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

    private func sheetCard(for month: LocalDay, interactive: Bool) -> some View {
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
                    .disabled(!interactive)
                    .accessibilityIdentifier("subscriptions.today")
                }

                HStack(spacing: 4) {
                    navChevron(systemName: "chevron.left", label: "上個月", id: "subscriptions.prevMonth", interactive: interactive) {
                        onStepMonth(-1)
                    }
                    navChevron(systemName: "chevron.right", label: "下個月", id: "subscriptions.nextMonth", interactive: interactive) {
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
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: isRegular ? 4 : 2), count: 7),
                spacing: rowSpacing
            ) {
                ForEach(days, id: \.self) { day in
                    let inMonth = day.month == month.month
                    let occs = inMonth ? (byDay[day] ?? []) : []
                    dayCell(
                        day: day,
                        inMonth: inMonth,
                        occurrences: occs,
                        cellHeight: rowHeight,
                        interactive: interactive
                    )
                }
            }
            .frame(minHeight: gridMinHeight, alignment: .top)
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
        interactive: Bool,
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
        .disabled(!interactive)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    @ViewBuilder
    private func dayCell(
        day: LocalDay,
        inMonth: Bool,
        occurrences: [SubscriptionOccurrence],
        cellHeight: CGFloat,
        interactive: Bool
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
            .disabled(!interactive)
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
            .scaleEffect(isSelected ? 1.12 : 1.0)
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

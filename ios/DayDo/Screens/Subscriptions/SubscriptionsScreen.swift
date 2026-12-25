import SwiftUI
import DayDoCore

/// Paid-service subscription calendar screen across iPhone (single scrolling column),
/// iPad (two-column split: large desk pad + right summary/list column), and Mac
/// (desktop top bar with 28pt controls, hover, right-click menus, no floating round button).
struct SubscriptionsScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accent) private var accent
    @Environment(\.isRegularWindow) private var isRegular
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var isActive: Bool = true

    @State private var shownMonth = LocalDay(year: 2026, month: 1, day: 1)
    /// The list changes as the new page comes into view, the amount once the old one is gone.
    @State private var listMonth = LocalDay(year: 2026, month: 1, day: 1)
    @State private var amountMonth = LocalDay(year: 2026, month: 1, day: 1)
    @State private var initializedMonth = false
    @State private var selectedDay: LocalDay?
    @State private var sortMode: SubscriptionSchedule.SortMode = .date
    @State private var curlState = MonthPageTurn(duration: Motion.deskPadTurnDuration)
    @State private var padScroll = ScrollOffset()
    @State private var deletingTask: TodoTask?

    private var defaultCurrency: String {
        model.defaults.string(forKey: "lastSubscriptionCurrency") ?? "TWD"
    }

    private func summary(of month: LocalDay) -> SubscriptionMonthSummary {
        SubscriptionSchedule.monthSummary(
            tasks: model.subscriptionTasks,
            month: month,
            today: model.today
        )
    }

    var body: some View {
        Group {
            if Platform.isMac {
                macBody
            } else if isRegular {
                padBody
            } else {
                phoneBody
            }
        }
        .background(Palette.background.ignoresSafeArea())
        .confirmationDialog(
            "刪除訂閱「\(deletingTask?.title ?? "")」？它會移到垃圾桶。",
            isPresented: Binding(get: { deletingTask != nil }, set: { if !$0 { deletingTask = nil } }),
            titleVisibility: .visible
        ) {
            Button("刪除訂閱", role: .destructive) {
                guard let id = deletingTask?.id else { return }
                Task { await model.deleteTask(id: id) }
            }
        }
        .onAppear {
            syncInitialMonthIfNeeded()
        }
        .onChange(of: isActive) { _, active in
            if active {
                syncInitialMonthIfNeeded()
            } else {
                curlState.cancel()
                selectedDay = nil
                shownMonth = model.today.firstOfMonth
                listMonth = model.today.firstOfMonth
                amountMonth = model.today.firstOfMonth
            }
        }
        .task(id: model.revision) {
            await SubscriptionIconCache.shared.prewarm(tasks: model.subscriptionTasks)
        }
    }

    private var phoneBody: some View {
        ZStack(alignment: .top) {
            ScrollView {
                VStack(spacing: 14) {
                    SubscriptionAmountHeader(
                        summary: summary(of: amountMonth),
                        today: model.today,
                        defaultCurrency: defaultCurrency
                    )
                    .padding(.top, 50)

                    deskPad

                    SubscriptionListSection(
                        shownMonth: listMonth,
                        today: model.today,
                        summary: summary(of: listMonth),
                        allTasks: model.subscriptionTasks,
                        selectedDay: selectedDay,
                        sortMode: $sortMode,
                        onClearDayFilter: clearDayFilter,
                        onAdd: openNewSubscription,
                        onEdit: openEditSubscription,
                        onStop: stopSubscription,
                        onResume: resumeSubscription,
                        onRequestDelete: { deletingTask = $0 }
                    )
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 120)
            }
            .enclosingScrollsToTop(isActive)

            ScreenHeader {
                Text("訂閱")
                    .txt(17, .bold)
                    .foregroundStyle(Palette.text)
            } trailing: {
                HeaderAction(systemName: "plus", label: "新增訂閱") {
                    openNewSubscription()
                }
                .accessibilityIdentifier("subscriptions.add")
            }
        }
    }

    private var padBody: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("訂閱")
                    .txt(22, .bold)
                    .foregroundStyle(Palette.text)
                Spacer()
                Button {
                    openNewSubscription()
                } label: {
                    Label("新增訂閱", systemImage: "plus")
                        .txt(14, .semibold)
                        .foregroundStyle(accent.onAccent)
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                        .background(Capsule().fill(accent.color))
                }
                .buttonStyle(.press)
                .hoverEffect(.highlight)
                .accessibilityIdentifier("subscriptions.add")
            }
            .padding(.horizontal, 24)
            .padding(.top, 14)
            .padding(.bottom, 10)

            twoColumnWorkspace(rightWidthRatio: 0.39, minRightWidth: 320, maxRightWidth: 420)
        }
    }

    private var macBody: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("訂閱")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Palette.text)
                Spacer()
                Button {
                    openNewSubscription()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .semibold))
                        Text("新增訂閱")
                            .font(.system(size: 13, weight: .medium))
                    }
                    .foregroundStyle(accent.onAccent)
                    .padding(.horizontal, 10)
                    .frame(height: MacCalChrome.height)
                    .background(
                        RoundedRectangle(cornerRadius: MacCalChrome.cornerRadius, style: .continuous)
                            .fill(accent.color)
                    )
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .help("新增訂閱")
                .accessibilityIdentifier("subscriptions.add")
            }
            .padding(.horizontal, 20)
            .frame(height: 44)
            .background(Palette.background)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Palette.separator).frame(height: 1)
            }

            twoColumnWorkspace(rightWidthRatio: 0.36, minRightWidth: 320, maxRightWidth: 400)
        }
    }

    private func twoColumnWorkspace(
        rightWidthRatio: CGFloat,
        minRightWidth: CGFloat,
        maxRightWidth: CGFloat
    ) -> some View {
        GeometryReader { geo in
            let rightWidth = min(maxRightWidth, max(minRightWidth, geo.size.width * rightWidthRatio))
            HStack(alignment: .top, spacing: 0) {
                ScrollView {
                    deskPad
                        .padding(.horizontal, 24)
                        .padding(.top, 20)
                        .padding(.bottom, 28)
                }
                .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in
                    padScroll.y = y
                }
                // A page on its way over rises past the top of the column, unless the pad is scrolled under it.
                .scrollClipDisabled(curlState.isAnimating && padScroll.y <= 20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if Platform.isMac {
                    Rectangle().fill(Palette.separator).frame(width: 1)
                }

                ScrollView {
                    VStack(spacing: 18) {
                        SubscriptionAmountHeader(
                            summary: summary(of: amountMonth),
                            today: model.today,
                            defaultCurrency: defaultCurrency
                        )
                        .padding(.top, 6)

                        SubscriptionListSection(
                            shownMonth: listMonth,
                            today: model.today,
                            summary: summary(of: listMonth),
                            allTasks: model.subscriptionTasks,
                            selectedDay: selectedDay,
                            sortMode: $sortMode,
                            onClearDayFilter: clearDayFilter,
                            onAdd: openNewSubscription,
                            onEdit: openEditSubscription,
                            onStop: stopSubscription,
                            onResume: resumeSubscription,
                            onRequestDelete: { deletingTask = $0 }
                        )
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 16)
                    .padding(.bottom, 32)
                }
                .frame(width: rightWidth)
                .frame(maxHeight: .infinity)
            }
        }
    }

    private var deskPad: some View {
        SubscriptionDeskPad(
            shownMonth: shownMonth,
            today: model.today,
            tasks: model.subscriptionTasks,
            selectedDay: selectedDay,
            curlState: curlState,
            onSelectDay: toggleDaySelection,
            onStepMonth: stepMonth,
            onReleaseTurn: releaseTurn(complete:speed:),
            onJumpToday: jumpToToday
        )
    }

    private func syncInitialMonthIfNeeded() {
        guard !initializedMonth else { return }
        let current = model.today.firstOfMonth
        shownMonth = current
        listMonth = current
        amountMonth = current
        initializedMonth = true
    }

    private func toggleDaySelection(_ day: LocalDay) {
        withAnimation(Motion.subscriptionPop(reduceMotion)) {
            selectedDay = (selectedDay == day) ? nil : day
        }
    }

    private func clearDayFilter() {
        withAnimation(Motion.subscriptionPop(reduceMotion)) {
            selectedDay = nil
        }
    }

    private func stepMonth(_ delta: Int) {
        let target = shownMonth.adding(months: delta).firstOfMonth
        navigateMonth(to: target)
    }

    private func jumpToToday() {
        let target = model.today.firstOfMonth
        navigateMonth(to: target)
    }

    private func navigateMonth(to target: LocalDay) {
        selectedDay = nil
        curlState.navigate(
            from: shownMonth,
            to: target,
            reduceMotion: reduceMotion,
            onCommitMonth: { shownMonth = $0 },
            onReveal: { listMonth = $0 },
            onLand: { amountMonth = $0 }
        )
    }

    private func openNewSubscription() {
        model.openSubscriptionEditor(.create())
    }

    private func openEditSubscription(_ task: TodoTask) {
        model.openSubscriptionEditor(.edit(taskId: task.id))
    }

    private func releaseTurn(complete: Bool, speed: CGFloat) {
        if complete { selectedDay = nil }
        curlState.release(
            complete: complete,
            speed: speed,
            onCommitMonth: { shownMonth = $0 },
            onReveal: { listMonth = $0 },
            onLand: { amountMonth = $0 }
        )
    }

    private func stopSubscription(_ task: TodoTask) {
        Task { await model.stopSubscription(UpdateTaskInput(taskId: task.id)) }
    }

    private func resumeSubscription(_ task: TodoTask) {
        Task {
            if case .needsNew(let prefill) = await model.resumeSubscription(UpdateTaskInput(taskId: task.id)) {
                model.openSubscriptionEditor(.create(prefill: prefill))
            }
        }
    }
}

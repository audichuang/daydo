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
    @State private var settledMonth = LocalDay(year: 2026, month: 1, day: 1)
    @State private var initializedMonth = false
    @State private var selectedDay: LocalDay?
    @State private var sortMode: SubscriptionSchedule.SortMode = .date
    @State private var curlState = SubscriptionPadCurlState()
    @State private var deletingTask: TodoTask?

    private var defaultCurrency: String {
        model.defaults.string(forKey: "lastSubscriptionCurrency") ?? "TWD"
    }

    private var activeSummary: SubscriptionMonthSummary {
        SubscriptionSchedule.monthSummary(
            tasks: model.subscriptionTasks,
            month: settledMonth,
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
                settledMonth = model.today.firstOfMonth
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
                        summary: activeSummary,
                        today: model.today,
                        defaultCurrency: defaultCurrency
                    )
                    .padding(.top, 50)

                    deskPad

                    SubscriptionListSection(
                        shownMonth: settledMonth,
                        today: model.today,
                        summary: activeSummary,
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
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if Platform.isMac {
                    Rectangle().fill(Palette.separator).frame(width: 1)
                }

                ScrollView {
                    VStack(spacing: 18) {
                        SubscriptionAmountHeader(
                            summary: activeSummary,
                            today: model.today,
                            defaultCurrency: defaultCurrency
                        )
                        .padding(.top, 6)

                        SubscriptionListSection(
                            shownMonth: settledMonth,
                            today: model.today,
                            summary: activeSummary,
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
            onJumpToday: jumpToToday
        )
    }

    private func syncInitialMonthIfNeeded() {
        guard !initializedMonth else { return }
        let current = model.today.firstOfMonth
        shownMonth = current
        settledMonth = current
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
            onLand: { settledMonth = $0 }
        )
    }

    private func openNewSubscription() {
        model.openSubscriptionEditor(.create())
    }

    private func openEditSubscription(_ task: TodoTask) {
        model.openSubscriptionEditor(.edit(taskId: task.id))
    }

    private func stopSubscription(_ task: TodoTask) {
        guard !model.isViewer(projectId: task.projectId),
              let rrule = task.repeat,
              let stopped = SubscriptionSchedule.stoppedRRule(rrule, on: model.today) else {
            return
        }
        var patch = UpdateTaskInput(taskId: task.id)
        patch.repeat = .set(stopped)
        let finalPatch = patch
        Task {
            await model.perform { try await $0.updateTask(finalPatch) }
        }
    }

    private func resumeSubscription(_ task: TodoTask) {
        guard !model.isViewer(projectId: task.projectId),
              let sub = task.subscription,
              let start = task.schedule?.startDay,
              let rrule = task.repeat,
              let decision = SubscriptionSchedule.resumeAction(start: start, rrule: rrule, today: model.today) else {
            return
        }
        switch decision {
        case .removeUntil(let resumedRRule):
            var patch = UpdateTaskInput(taskId: task.id)
            patch.repeat = .set(resumedRRule)
            let finalPatch = patch
            Task {
                await model.perform { try await $0.updateTask(finalPatch) }
            }
        case .createNew(let startDay, let resumedRRule):
            let prefill = SubscriptionEditorPrefill(
                title: task.title,
                amount: sub.amount,
                currency: sub.currency,
                icon: sub.icon,
                repeatRule: resumedRRule,
                firstChargeDay: startDay,
                reminders: task.reminders,
                projectId: task.projectId,
                note: task.content,
                resumedFromStoppedNotice: true
            )
            model.openSubscriptionEditor(.create(prefill: prefill))
        }
    }
}

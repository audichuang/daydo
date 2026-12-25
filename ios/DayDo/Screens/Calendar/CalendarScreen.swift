import Observation
import SwiftUI
import DayDoCore

/// 日曆: 清單 (date grid + the selected day's items, 2a/2b), 年, 月 (event
/// bars, 2c), and 週／3日／日 time grids.
struct CalendarScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accent) private var accent
    @Environment(\.isRegularWindow) private var isRegular
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var isActive: Bool = true

    @AppStorage("calendarViewMode") private var modeRaw = Self.overviewMode.rawValue
    @AppStorage("calendarCollapsed") private var collapsed = false
    @AppStorage("agendaTimeline") private var timelineStyle = false
    @AppStorage("weekAgendaStyle") private var weekAgendaStyle = false
    @AppStorage("calendarShowCompleted") private var showCompleted = true
    @State private var selected: LocalDay?
    @State private var month: LocalDay?
    @State private var memberFilter: String?
    @State private var projectFilter: String?
    @State private var query = ResidentQuery<CalReload, CalendarProjection.LoadedTasks>(
        initialValue: CalendarProjection.LoadedTasks(),
        isSameQuery: { $0.queryKey == $1.queryKey }
    )
    @State private var arrangeQuery = ResidentQuery<ArrangeReload, [TodoTask]>(
        initialValue: [],
        isSameQuery: { $0.queryKey == $1.queryKey }
    )
    @State private var showArrangePanel = false
    @State private var drag = CalendarDragState()
    /// Month mode turns its page like a desk calendar; the other modes slide.
    @State private var monthTurn = MonthPageTurn(duration: Motion.calendarTurnDuration)
    @State private var monthScroll = ScrollOffset()
    @State private var cache = CalendarDerivedCache()
    @State private var shiftDir = 0
    @State private var pageSequence = 0
    @State private var dateSelectionHaptic = 0
    @State private var pageShiftHaptic = 0
    @State private var scheduleEdits = CalendarScheduleEdits()
    @State private var gridDragLock = GridDragLock()
    @State private var listScrollPosition = ScrollPosition(edge: .top)
    @State private var yearScrollPosition = ScrollPosition(edge: .top)
    @State private var monthScrollPosition = ScrollPosition(edge: .top)
    @State private var timeGridScrollReset = 0
    @AppStorage("macCalendarSidebar") private var showMacSidebar = true
    /// Shared with the tasks tab's detail pane so both open at the width the user chose.
    @AppStorage(MacWorkspaceLayout.detailPreferenceKey) private var macDetailWidth: Double = Double(MacWorkspaceLayout.defaultDetailWidth)
    @State private var canvasWidth: CGFloat = 1400
    @State private var showPadFilterPopover = false
    /// When iPad enters Day view from Month "+N", remember `.month` so the header offers a back button.
    @State private var returnModeFromDay: CalMode?
    /// In a narrow Mac window the sidebar steps aside while the detail pane is open, so the
    /// grid keeps a readable width.
    private var macSidebarVisible: Bool {
        MacWorkspaceLayout.calendarSidebarVisible(
            requested: showMacSidebar,
            workspaceWidth: canvasWidth,
            detailOpen: model.inlineCalendarTaskId != nil,
            arrangeOpen: showArrangePanel
        )
    }

    private var tasks: [TodoTask] { query.value.tasks }
    private var projectedKeys: Set<CalendarProjection.ProjectedKey> { query.value.projectedKeys }
    private var tasksVersion: Int { query.version }
    private var arrangeTasks: [TodoTask] { arrangeQuery.value }

    private func isProjected(_ task: TodoTask) -> Bool {
        query.value.isProjected(task)
    }

    private var currentReload: CalReload {
        CalReload(range: range, member: effectiveMemberFilter, completed: showCompleted, revision: model.revision)
    }

    private var activeReload: CalReload? {
        isActive ? currentReload : nil
    }

    /// The last load covers the month on show and both months the next turn can uncover.
    private var pageIsLoaded: Bool {
        guard let loaded = query.loadedKey,
              let first = MonthLayout.gridDays(for: shownMonth.adding(months: -1)).first,
              let last = MonthLayout.gridDays(for: shownMonth.adding(months: 1)).last else { return false }
        let wanted = currentReload
        return loaded.member == wanted.member && loaded.completed == wanted.completed
            && loaded.range.contains(first) && loaded.range.contains(last)
    }

    private var currentArrangeReload: ArrangeReload {
        ArrangeReload(project: projectFilter, member: effectiveMemberFilter, revision: model.revision)
    }

    private var activeArrangeReload: ArrangeReload? {
        (isActive && isRegular && showArrangePanel) ? currentArrangeReload : nil
    }

    /// Mac has no 清單 mode (small month beside a day agenda is a tablet layout); a stored
    /// `list` from before this change opens as the month view instead.
    var mode: CalMode {
        let m = CalMode(rawValue: modeRaw) ?? .list
        return Platform.isMac && m == .list ? .month : m
    }
    /// The overview a year-month tap or deep link lands on.
    static var overviewMode: CalMode { Platform.isMac ? .month : .list }
    var sel: LocalDay { selected ?? model.today }
    var shownMonth: LocalDay { month ?? sel.firstOfMonth }
    private var effectiveMemberFilter: String? {
        MemberFilter.effectiveFilter(memberFilter, among: model.filterMembers)
    }
    private var showOwnerAvatars: Bool {
        model.filterMembers.count > 1 && effectiveMemberFilter == nil
    }

    private var macColumns: MacWorkspaceLayout.CalendarColumns {
        MacWorkspaceLayout.calendarColumns(
            workspaceWidth: canvasWidth, sidebarVisible: macSidebarVisible,
            detailOpen: model.inlineCalendarTaskId != nil, arrangeOpen: showArrangePanel,
            preferredDetailWidth: CGFloat(macDetailWidth)
        )
    }

    var body: some View {
        Group {
            if isRegular {
                regularBody
            } else {
                compactBody
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { canvasWidth = $0 }
        .sensoryFeedback(.selection, trigger: dateSelectionHaptic)
        .sensoryFeedback(.selection, trigger: modeRaw)
        .sensoryFeedback(.impact(weight: .light), trigger: pageShiftHaptic)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(isRegular ? .hidden : .automatic, for: .navigationBar)
        .task(id: activeReload) {
            // Redrawing the grid halfway through a turn makes the paper stutter.
            while monthTurn.isAnimating, pageIsLoaded, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
            }
            await load(for: activeReload)
        }
        .task(id: activeArrangeReload) {
            await loadArrange(for: activeArrangeReload)
        }
        .onAppear { applyPendingCalendarDay() }
        .onChange(of: model.calendarCommandTrigger) { _, _ in
            guard isActive, let action = model.calendarCommandAction else { return }
            model.calendarCommandAction = nil
            switch action {
            case .previous: shift(-1)
            case .next: shift(1)
            case .today: goToday()
            case .setMode(let targetMode):
                if mode != targetMode {
                    setMode(targetMode)
                }
            case .closeArrange:
                closeArrangePanel()
            }
        }
        .onChange(of: model.inlineCalendarTaskId) { _, newId in
            if newId != nil && showArrangePanel {
                closeArrangePanel()
            }
        }
        .onChange(of: isRegular) { _, regular in
            if !regular && showArrangePanel {
                showArrangePanel = false
            }
        }
        .onChange(of: CalActivation(isActive: isActive, navTrigger: model.calendarNavigationTrigger)) { old, new in
            if !new.isActive {
                gridDragLock.isActive = false
                monthTurn.cancel()
                if drag.horizontalOffset != 0 { drag.horizontalOffset = 0 }
                if drag.collapseY != 0 { drag.collapseY = 0 }
                return
            }
            if !old.isActive {
                resetForTabEntry()
            }
            if model.calendarNavigationDay != nil {
                applyPendingCalendarDay()
            }
        }
        .onChange(of: model.filterMembers) { _, _ in
            if effectiveMemberFilter != memberFilter {
                memberFilter = effectiveMemberFilter
            }
        }
        .onChange(of: showCompleted) { _, newValue in
            model.syncCalendarShowCompletedToWidget(newValue)
        }
    }

    private var regularBody: some View {
        let padHasDetail = !Platform.isMac && model.inlineCalendarTaskId != nil
        let workspace = HStack(spacing: 0) {
                if Platform.isMac && macSidebarVisible {
                    CalendarMacSidebar(
                        shownMonth: shownMonth,
                        selected: sel,
                        dayDotColors: cache.dayDotColors(
                            tasksVersion: tasksVersion,
                            projectFilter: projectFilter,
                            month: shownMonth,
                            projects: model.projects,
                            tasks: tasks
                        ),
                        projectFilter: $projectFilter,
                        openMonth: { m in
                            shiftPage(direction: 0) {
                                month = m
                                selected = m
                                if mode == .year { modeRaw = CalMode.month.rawValue }
                            }
                        },
                        openDay: { d in
                            shiftPage(direction: 0) {
                                selected = d
                                month = d.firstOfMonth
                                if mode == .year { modeRaw = CalMode.day.rawValue }
                            }
                        }
                    )
                    Rectangle().fill(Palette.separator).frame(width: MacWorkspaceLayout.calendarDivider).ignoresSafeArea()
                }
                ZStack(alignment: .bottomTrailing) {
                    VStack(spacing: 0) {
                        if Platform.isMac {
                            macHeader
                        } else {
                            padHeader
                        }
                        // The Mac sidebar already shows the chosen list; no duplicate chip.
                        if model.filterMembers.count > 1 || (projectFilter != nil && !(Platform.isMac && macSidebarVisible)) {
                            filters.padding(.horizontal, 16).padding(.top, !Platform.isMac ? 4 : 0).padding(.bottom, 6)
                        }
                        // The panel sits beside the calendar, not over it, so every column
                        // (Saturday included) stays a reachable drop target.
                        HStack(spacing: 0) {
                            content
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                            if showArrangePanel {
                                CalendarArrangePanel(
                                    tasks: arrangeTasks,
                                    panelWidth: Platform.isMac ? macColumns.arrangeWidth : PadPanelLayout.arrangeWidth(for: canvasWidth),
                                    onClose: { showArrangePanel = false }
                                )
                                .transition(reduceMotion ? .opacity : .move(edge: .trailing))
                            }
                        }
                        .animation(Motion.drawer(reduceMotion), value: showArrangePanel)
                    }
                    if !Platform.isMac && !showArrangePanel && !model.isViewer(projectId: projectFilter) {
                        VStack {
                            Spacer(minLength: 0)
                            HStack {
                                Spacer(minLength: 0)
                                ComposeFAB { compose(day: sel, minute: nil) }
                            }
                        }
                        .ignoresSafeArea(.keyboard)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if Platform.isMac, let id = model.inlineCalendarTaskId {
                    // Mac calendar: fixed right-side inspector column beside the grid,
                    // using AppModel's single-editor guard.
                    Rectangle()
                        .fill(Palette.separator)
                        .frame(width: MacWorkspaceLayout.calendarDivider)
                        .ignoresSafeArea()
                    TaskDetailContent(taskId: id, isInline: true, showCloseButton: true) {
                        withAnimation(Motion.layout(reduceMotion)) {
                            model.closeInlineDetail(.calendar, showing: id)
                        }
                    }
                    .id(id)
                    .frame(width: macColumns.detailWidth)
                    .frame(maxHeight: .infinity)
                }
            }
        return ZStack {
            Palette.background.ignoresSafeArea()
            if !Platform.isMac {
                PadModalWorkspace(isObscured: padHasDetail) {
                    workspace
                        .background(Palette.background.ignoresSafeArea())
                        .toolbar(.hidden, for: .navigationBar)
                } overlays: {
                    // iPad calendar: shared right slide-in detail panel; the calendar stays full width.
                    PadDetailPanel(taskId: model.inlineCalendarTaskId) { id in
                        model.closeInlineDetail(.calendar, showing: id)
                    }
                }
            } else {
                workspace
            }
        }
    }

    // Compact (iPhone / narrow split): keep the flat view tree free of regular-width
    // inspector wrappers and `.accessibilityHidden(false)` so CompactTabContent's
    // resident-tab accessibility hiding is never overridden while inactive.
    private var compactBody: some View {
        ZStack(alignment: .bottomTrailing) {
            VStack(spacing: 0) {
                header
                if model.filterMembers.count > 1 || projectFilter != nil {
                    filters.padding(.horizontal, 16).padding(.bottom, 6)
                }
                content
            }
            if !model.isViewer(projectId: projectFilter) {
                ComposeFAB { compose(day: sel, minute: nil) }
            }
        }
    }

    private func resetForTabEntry() {
        gridDragLock.isActive = false
        monthTurn.cancel()
        if drag.horizontalOffset != 0 { drag.horizontalOffset = 0 }
        if drag.collapseY != 0 { drag.collapseY = 0 }
        scheduleEdits.reset()
        if selected != nil { selected = nil }
        if month != nil { month = nil }
        if memberFilter != nil { memberFilter = nil }
        if projectFilter != nil { projectFilter = nil }
        if returnModeFromDay != nil { returnModeFromDay = nil }
        if showArrangePanel { showArrangePanel = false }
        if shiftDir != 0 { shiftDir = 0 }
        switch mode {
        case .list:
            if listScrollPosition.isPositionedByUser || listScrollPosition.edge != .top {
                listScrollPosition.scrollTo(edge: .top)
            }
        case .year:
            if yearScrollPosition.isPositionedByUser || yearScrollPosition.edge != .top {
                yearScrollPosition.scrollTo(edge: .top)
            }
        case .month:
            if monthScrollPosition.isPositionedByUser || monthScrollPosition.edge != .top {
                monthScrollPosition.scrollTo(edge: .top)
            }
        case .week where weekAgendaStyle:
            break
        case .week, .threeDay, .day:
            timeGridScrollReset += 1
        }
    }

    private func applyPendingCalendarDay() {
        guard let day = model.calendarNavigationDay else { return }
        let next = viewport.landing(on: day, dayView: model.calendarNavigationOpensDayView, overview: Self.overviewMode)
        model.calendarNavigationDay = nil
        model.calendarNavigationOpensDayView = false
        memberFilter = nil
        projectFilter = nil
        selected = next.selected
        month = next.shownMonth
        // Direct jump without animation or haptic on deep-link navigation.
        monthTurn.cancel()
        shiftDir = 0
        pageSequence += 1
        if next.mode != mode {
            modeRaw = next.mode.rawValue
        }
    }

    // MARK: Header

    private var macHeader: some View {
        HStack(spacing: 8) {
            MacCalendarIconButton(systemName: "sidebar.left", label: "顯示／隱藏側欄") {
                withAnimation(Motion.layout(reduceMotion)) {
                    if macSidebarVisible {
                        showMacSidebar = false
                    } else {
                        showMacSidebar = true
                        // A remembered hidden preference may be lifted without enough room
                        // for both trailing panes. Make the first click reveal the sidebar
                        // whenever possible, without dismissing an unconfirmed date draft.
                        if !macSidebarVisible {
                            showArrangePanel = false
                            model.closeCalendarDetailForAdjacentPanel()
                        }
                    }
                }
            }
            Text(title)
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(Palette.text)
                .lineLimit(1)
                .accessibilityIdentifier("calendarTitle")

            Spacer(minLength: 12)

            if !model.isViewer(projectId: projectFilter) {
                MacCalendarIconButton(systemName: "plus", label: "新增任務") {
                    compose(day: sel, minute: nil)
                }
            }

            MacCalendarModeMenu(mode: mode, isActive: isActive) {
                modeMenuItems(showShortcuts: true)
            }

            MacCalendarNavControl(
                onPrev: { shift(-1) },
                onToday: { goToday() },
                onNext: { shift(1) }
            )

            if mode == .week {
                MacCalendarIconButton(
                    systemName: weekAgendaStyle ? "calendar.day.timeline.left" : "square.grid.2x2",
                    label: weekAgendaStyle ? "切換為週時間軸" : "切換為週清單"
                ) {
                    shiftDir = 0
                    withAnimation(Motion.toggle(reduceMotion)) { weekAgendaStyle.toggle() }
                }
                .accessibilityIdentifier("weekLayoutToggle")
            }

            MacCalendarMoreMenu(isActive: isActive) {
                moreMenuContent
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    /// iPad regular width top bar: filter toggle + month title left; visible 今天 button,
    /// mode picker, and more menu right in one 50pt bar.
    private var padHeader: some View {
        let hasFilter = projectFilter != nil || effectiveMemberFilter != nil
        return HStack(spacing: 8) {
            if mode == .day && returnModeFromDay == .month {
                Button {
                    withAnimation(Motion.toggle(reduceMotion)) {
                        returnModeFromDay = nil
                        modeRaw = CalMode.month.rawValue
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 15, weight: .semibold))
                        Text("月")
                            .txt(15, .medium)
                    }
                    .foregroundStyle(accent.text)
                    .padding(.horizontal, 10)
                    .frame(height: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.press)
                .hoverEffect(.highlight)
                .accessibilityLabel("返回月檢視")
                .accessibilityIdentifier("calendarBackToMonth")
            }

            Button { showPadFilterPopover.toggle() } label: {
                Image(systemName: "sidebar.left")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(hasFilter ? accent.text : Palette.text)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .hoverEffect(.highlight)
            .accessibilityLabel("日曆篩選")
            .accessibilityIdentifier("calendarFilterToggle")
            .popover(isPresented: $showPadFilterPopover, arrowEdge: .top) {
                padFilterPopover
            }

            Button { goToday() } label: {
                Text(title)
                    .txt(22, .semibold)
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                    .padding(.horizontal, 4)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .hoverEffect(.highlight)
            .accessibilityLabel(title + "，點兩下回到今天")
            .accessibilityIdentifier("calendarTitle")

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                Button { toggleArrangePanel() } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "tray.and.arrow.down")
                            .font(.system(size: 15, weight: .medium))
                        Text("安排任務")
                            .txt(15, .medium)
                    }
                    .foregroundStyle(showArrangePanel ? accent.text : Palette.text)
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    .background(Capsule().fill(showArrangePanel ? accent.soft : Palette.control))
                    .contentShape(Capsule())
                }
                .buttonStyle(.press)
                .hoverEffect(.highlight)
                .accessibilityLabel("安排任務")
                .accessibilityAddTraits(showArrangePanel ? .isSelected : [])
                .accessibilityIdentifier("calendarArrange")

                Button { goToday() } label: {
                    Text("今天")
                        .txt(15, .medium)
                        .foregroundStyle(Palette.text)
                        .padding(.horizontal, 14)
                        .frame(height: 44)
                        .background(Capsule().fill(Palette.control))
                        .contentShape(Capsule())
                }
                .buttonStyle(.press)
                .hoverEffect(.highlight)
                .accessibilityLabel("回到今天")
                .accessibilityIdentifier("calendarToday")

                padModeMenuButton

                trailingActions
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 3)
        .frame(minHeight: 50)
    }

    private var padFilterPopover: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                Text("清單篩選")
                    .txt(13, .semibold)
                    .foregroundStyle(Palette.textSecondary)
                    .padding(.horizontal, 12)
                    .padding(.top, 12)
                    .padding(.bottom, 4)

                padFilterRow(
                    title: "全部清單",
                    isSelected: projectFilter == nil,
                    leading: {
                        Image(systemName: "tray.full")
                            .font(.system(size: 15))
                            .foregroundStyle(Palette.textSecondary)
                            .frame(width: 18)
                    }
                ) {
                    projectFilter = nil
                    showPadFilterPopover = false
                }

                ForEach(model.projects) { p in
                    padFilterRow(
                        title: p.name,
                        isSelected: projectFilter == p.id,
                        leading: {
                            ListDot(color: p.color, size: 10).frame(width: 18)
                        }
                    ) {
                        projectFilter = p.id
                        showPadFilterPopover = false
                    }
                }

                if model.filterMembers.count > 1 {
                    Rectangle()
                        .fill(Palette.separatorSoft)
                        .frame(height: 1)
                        .padding(.vertical, 6)
                        .padding(.horizontal, 12)

                    Text("成員篩選")
                        .txt(13, .semibold)
                        .foregroundStyle(Palette.textSecondary)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 4)

                    padFilterRow(
                        title: "全部成員",
                        isSelected: effectiveMemberFilter == nil,
                        leading: {
                            Image(systemName: "person.2")
                                .font(.system(size: 14))
                                .foregroundStyle(Palette.textSecondary)
                                .frame(width: 18)
                        }
                    ) {
                        memberFilter = nil
                        showPadFilterPopover = false
                    }

                    ForEach(model.filterMembers) { member in
                        padFilterRow(
                            title: member.isMe ? "\(member.name)（你）" : member.name,
                            isSelected: effectiveMemberFilter == member.id,
                            leading: {
                                OwnerAvatarBadge(member: member, size: 18)
                            }
                        ) {
                            memberFilter = member.id
                            showPadFilterPopover = false
                        }
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 12)
        }
        .frame(width: 260)
        .frame(maxHeight: 420)
        .background(Palette.card)
    }

    private func padFilterRow<Leading: View>(
        title: String,
        isSelected: Bool,
        @ViewBuilder leading: () -> Leading,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                leading()
                Text(title)
                    .txt(15, isSelected ? .semibold : .regular)
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(accent.text)
                }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? accent.soft : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var padModeMenuButton: some View {
        let label = HStack(spacing: 6) {
            Image(systemName: mode.icon).font(.system(size: 17, weight: .medium))
            Text(mode.label).txt(15, .medium)
        }
        .foregroundStyle(Palette.text)
        .padding(.horizontal, 12)
        .frame(height: 44)
        .contentShape(Rectangle())
        if isActive {
            Menu {
                modeMenuItems(showShortcuts: false)
            } label: {
                label
            }
            .hoverEffect(.highlight)
            .accessibilityLabel("切換檢視：目前\(mode.label)")
            .accessibilityIdentifier("calendarMode")
        } else {
            label.accessibilityHidden(true)
        }
    }

    var header: some View {
        HStack {
            modeMenuButton
            Spacer()
            titleButton
            Spacer()
            HStack(spacing: 0) {
                trailingActions
            }
            .padding(.horizontal, 2)
            .frame(height: 44)
            .glassEffect(.regular, in: .capsule)
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private func modeMenuItems(showShortcuts: Bool) -> some View {
        ForEach(CalMode.allCases.filter { !(Platform.isMac && $0 == .list) }) { m in
            let itemTitle = showShortcuts ? (m.macShortcutKey.map { "\(m.label)  \($0)" } ?? m.label) : m.label
            Button {
                setMode(m)
            } label: {
                if m == mode { Label(itemTitle, systemImage: "checkmark") } else { Label(itemTitle, systemImage: m.icon) }
            }
        }
    }

    @ViewBuilder
    private var modeMenuButton: some View {
        let iconLabel = Image(systemName: mode.icon)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(Palette.text)
            .frame(width: 44, height: 44)
            .glassEffect(.regular.interactive(), in: .circle)
        if isActive {
            Menu {
                modeMenuItems(showShortcuts: false)
            } label: {
                iconLabel
            }
            .hoverEffect(.highlight)
            .accessibilityLabel("切換檢視：目前\(mode.label)")
            .accessibilityIdentifier("calendarMode")
        } else {
            iconLabel.accessibilityHidden(true)
        }
    }

    private var titleButton: some View {
        Button { goToday() } label: {
            Text(title).txt(17, .bold).foregroundStyle(Palette.text)
        }
        .buttonStyle(.press)
        .hoverEffect(.highlight)
        .accessibilityLabel(title + "，點兩下回到今天")
        .accessibilityIdentifier("calendarTitle")
    }

    @ViewBuilder
    private var moreMenuContent: some View {
        if Platform.isMac {
            Button {
                toggleArrangePanel()
            } label: {
                if showArrangePanel {
                    Label("安排任務", systemImage: "checkmark")
                } else {
                    Label("安排任務", systemImage: "tray.and.arrow.down")
                }
            }
        }
        Button("回到今天", systemImage: "arrow.uturn.backward") { goToday() }
        Button(showCompleted ? "隱藏已完成" : "顯示已完成", systemImage: "checkmark.circle") { showCompleted.toggle() }
        Menu("清單篩選", systemImage: "line.3.horizontal.decrease") {
            Button {
                projectFilter = nil
            } label: { if projectFilter == nil { Label("全部清單", systemImage: "checkmark") } else { Text("全部清單") } }
            ForEach(model.projects) { p in
                Button {
                    projectFilter = p.id
                } label: { if projectFilter == p.id { Label(p.name, systemImage: "checkmark") } else { Text(p.name) } }
            }
        }
        if mode == .list {
            Button(collapsed ? "展開整個月份" : "收合成單週", systemImage: "rectangle.compress.vertical") {
                withAnimation(Motion.layout(reduceMotion)) {
                    collapsed.toggle()
                }
            }
        }
    }

    @ViewBuilder
    private var trailingActions: some View {
        if mode == .list {
            HeaderAction(systemName: timelineStyle ? "list.bullet.rectangle" : "calendar.day.timeline.left", label: timelineStyle ? "切換為卡片清單" : "切換為時間軸清單") {
                withAnimation(Motion.toggle(reduceMotion)) { timelineStyle.toggle() }
            }
        }
        if mode == .week {
            HeaderAction(
                systemName: weekAgendaStyle ? "calendar.day.timeline.left" : "square.grid.2x2",
                label: weekAgendaStyle ? "切換為週時間軸" : "切換為週清單"
            ) {
                shiftDir = 0
                withAnimation(Motion.toggle(reduceMotion)) { weekAgendaStyle.toggle() }
            }
            .accessibilityIdentifier("weekLayoutToggle")
        }
        let ellipsisLabel = Image(systemName: "ellipsis").font(.system(size: 17, weight: .medium)).foregroundStyle(Palette.text).frame(width: 44, height: 40)
        if isActive {
            Menu {
                moreMenuContent
            } label: {
                ellipsisLabel
            }
            .hoverEffect(.highlight)
            .accessibilityLabel("更多選項")
        } else {
            ellipsisLabel.accessibilityHidden(true)
        }
    }

    var title: String {
        let thisYear = model.today.year
        let includeYear = Platform.isMac
        switch mode {
        case .year: return "\(String(shownMonth.year)) 年"
        case .day where Platform.isMac:
            return "\(String(sel.year)) 年 \(DateText.full(sel))"
        case .week, .threeDay, .day:
            let d = rangeDays.first ?? sel
            return (!includeYear && d.year == thisYear) ? "\(d.month)月" : "\(String(d.year)) 年 \(d.month) 月"
        default:
            return (!includeYear && shownMonth.year == thisYear) ? "\(shownMonth.month)月" : "\(String(shownMonth.year)) 年 \(shownMonth.month) 月"
        }
    }

    var filters: some View {
        HStack(spacing: 6) {
            if model.filterMembers.count > 1 {
                MemberFilterChips(
                    members: model.filterMembers,
                    selection: Binding(get: { effectiveMemberFilter }, set: { memberFilter = $0 })
                )
            }
            if let p = model.project(projectFilter) {
                Button { projectFilter = nil } label: {
                    HStack(spacing: 4) { ListDot(color: p.color); Text(p.name).txt(13, .semibold); Image(systemName: "xmark").font(.system(size: 11, weight: .bold)) }
                        .foregroundStyle(Palette.textNav).padding(.horizontal, 12).frame(height: 30)
                        .overlay(Capsule().strokeBorder(Palette.separator))
                }
                .buttonStyle(.press)
                .accessibilityLabel("移除清單篩選：\(p.name)")
            }
            Spacer()
        }
    }

    // MARK: Data

    private var viewport: CalendarProjection.Viewport {
        CalendarProjection.Viewport(mode: mode, selected: sel, shownMonth: shownMonth, collapsed: collapsed)
    }

    var rangeDays: [LocalDay] { viewport.visibleDays }

    var range: ClosedRange<LocalDay> {
        let grid = mode == .list ? cache.gridDays(for: shownMonth) : nil
        return viewport.queryRange(monthGridDays: grid)
    }

    private func load(for reload: CalReload?) async {
        let outcome = await query.run(activeKey: reload) { key in
            try await CalendarProjection.loadTasks(
                from: model.api,
                in: key.range,
                includeCompleted: key.completed,
                memberId: key.member
            )
        } apply: { sameQuery, commit in
            if sameQuery {
                withAnimation(Motion.layout(reduceMotion)) { commit() }
            } else {
                commit()
            }
        }
        if case .failed(let error) = outcome {
            model.errorMessage = error.localizedDescription
        }
    }

    private func loadArrange(for reload: ArrangeReload?) async {
        let outcome = await arrangeQuery.run(activeKey: reload) { key in
            let q = TaskQuery(projectId: key.project, includeCompleted: false, memberId: key.member)
            let active = try await model.api.listTasks(q)
            return TaskGrouping.undatedTasks(active)
        } apply: { sameQuery, commit in
            if sameQuery {
                withAnimation(Motion.layout(reduceMotion)) { commit() }
            } else {
                commit()
            }
        }
        if case .failed(let error) = outcome {
            model.errorMessage = error.localizedDescription
        }
    }

    private func toggleArrangePanel() {
        withAnimation(Motion.drawer(reduceMotion)) {
            let opening = !showArrangePanel
            showArrangePanel = opening
            if opening {
                model.closeCalendarDetailForAdjacentPanel()
            }
        }
    }

    private func closeArrangePanel() {
        guard showArrangePanel else { return }
        withAnimation(Motion.drawer(reduceMotion)) {
            showArrangePanel = false
        }
    }

    private func canScheduleArrangedTask(_ taskId: String) -> Bool {
        guard let task = arrangeTasks.first(where: { $0.id == taskId }) else { return false }
        return !model.isViewer(projectId: task.projectId)
    }

    private func dropArrangedTask(_ taskId: String, onto day: LocalDay) -> Bool {
        guard canScheduleArrangedTask(taskId) else { return false }
        let schedule = TimeGridDrag.allDaySchedule(on: day)
        assignArrangedTask(taskId: taskId, schedule: schedule)
        return true
    }

    private func dropArrangedTask(_ taskId: String, onto day: LocalDay, startMinute: Int) -> Bool {
        guard canScheduleArrangedTask(taskId) else { return false }
        let schedule = TimeGridDrag.timedSlotSchedule(on: day, startMinute: startMinute, in: model.timeZone)
        assignArrangedTask(taskId: taskId, schedule: schedule)
        return true
    }

    private func assignArrangedTask(taskId: String, schedule: Schedule) {
        scheduleEdits.assign(taskId, to: schedule, model: model) {
            await load(for: currentReload)
            await loadArrange(for: activeArrangeReload)
        }
    }

    private func handlePinchStep(_ direction: CalendarProjection.PinchDirection) {
        guard let target = CalendarProjection.pinchTarget(from: mode, direction: direction) else { return }
        setMode(target)
    }

    var filtered: [TodoTask] {
        cache.filteredTasks(tasksVersion: tasksVersion, projectFilter: projectFilter, tasks: tasks)
    }

    private enum PageHaptic {
        case none, selection, pageShift
    }

    /// Sets `shiftDir` before entering `withAnimation` so `pageTransition` reads the target direction.
    private func shiftPage(
        direction: Int,
        token: MotionToken = Motion.toggle,
        haptic: PageHaptic = .selection,
        bumpPage: Bool = true,
        update: () -> Void
    ) {
        monthTurn.cancel()
        shiftDir = direction
        switch haptic {
        case .none: break
        case .selection: dateSelectionHaptic += 1
        case .pageShift: pageShiftHaptic += 1
        }
        withAnimation(token(reduceMotion)) {
            update()
            if bumpPage {
                pageSequence += 1
            }
        }
    }

    private func openDayView(_ d: LocalDay) {
        shiftPage(direction: 0) {
            selected = d
            month = d.firstOfMonth
            modeRaw = CalMode.day.rawValue
        }
    }

    private func openDayFromMonth(_ d: LocalDay) {
        returnModeFromDay = .month
        openDayView(d)
    }

    private func selectMonthDay(_ d: LocalDay) {
        if d.month != shownMonth.month {
            turnMonth(to: d.firstOfMonth, selecting: d)
        } else {
            shiftPage(direction: 0, bumpPage: false) { selected = d }
        }
    }

    private func turnMonth(to target: LocalDay, selecting day: LocalDay) {
        pageShiftHaptic += 1
        monthTurn.navigate(from: shownMonth, to: target, reduceMotion: reduceMotion) { _ in
            month = target
            selected = day
        }
    }

    func goToday() {
        shiftPage(direction: 0) {
            selected = model.today
            month = model.today.firstOfMonth
        }
    }

    private func setMode(_ targetMode: CalMode) {
        let next = viewport.switchingMode(to: targetMode)
        withAnimation(Motion.toggle(reduceMotion)) {
            if next.shownMonth != shownMonth { month = next.shownMonth }
            if next.selected != sel { selected = next.selected }
            modeRaw = next.mode.rawValue
        }
    }

    func applyShift(_ dir: Int) {
        let next = viewport.shifted(by: dir)
        month = next.shownMonth
        if mode != .year {
            selected = next.selected
        }
    }

    func shift(_ dir: Int) {
        if mode == .month {
            let next = viewport.shifted(by: dir)
            turnMonth(to: next.shownMonth, selecting: next.selected)
            return
        }
        shiftPage(direction: dir, token: Motion.page, haptic: .pageShift) {
            applyShift(dir)
        }
    }

    func compose(day: LocalDay, minute: Int?, endMinute: Int? = nil) {
        guard !model.isViewer(projectId: projectFilter) else { return }
        model.openComposer(ComposeRequest(projectId: projectFilter, day: day, minute: minute, endMinute: endMinute))
    }

    private func openCalendarTask(_ id: String) {
        model.openCalendarTask(id)
    }

    private func moveTask(_ task: TodoTask, to draft: DateDraft) {
        scheduleEdits.move(task, to: draft, model: model) {
            await load(for: currentReload)
        }
    }

    private var pageTransition: AnyTransition {
        if reduceMotion || shiftDir == 0 {
            return .opacity
        }
        return shiftDir > 0
            ? .asymmetric(insertion: .move(edge: .trailing), removal: .move(edge: .leading))
            : .asymmetric(insertion: .move(edge: .leading), removal: .move(edge: .trailing))
    }

    private func finishHorizontalSwipe(tx: CGFloat, vx: CGFloat) {
        let projected = tx + vx * 0.12
        let turns = abs(tx) > 70 || (abs(vx) > 450 && abs(projected) > 40)
        let dir = projected < 0 ? 1 : -1
        if mode == .month, monthTurn.isDragging {
            let completes = turns && (dir > 0) == monthTurn.isForward
            if completes { pageShiftHaptic += 1 }
            monthTurn.release(complete: completes, speed: monthTurn.covered(vx, isRegular: isRegular)) { _ in applyShift(dir) }
        } else if mode == .month {
            // No page in hand: motion is reduced, or something else already ended this turn.
            if turns && reduceMotion { shift(dir) }
        } else if turns {
            shiftPage(direction: dir, token: Motion.page, haptic: .pageShift) {
                applyShift(dir)
                drag.horizontalOffset = 0
            }
        } else {
            withAnimation(Motion.pageSnapBack(reduceMotion)) {
                drag.horizontalOffset = 0
            }
        }
    }

    private var horizontalOnlySwipe: CalendarPanGesture {
        CalendarPanGesture(
            allowLeftEdgeRightward: isRegular,
            canBegin: { !gridDragLock.isActive },
            allowVertical: { false },
            verticalShouldBegin: { _ in false },
            onHorizontalChanged: { tx in
                if mode == .month {
                    dragMonthPage(tx)
                } else if !reduceMotion {
                    drag.horizontalOffset = tx * 0.9
                }
            },
            onHorizontalEnded: { tx, vx in
                finishHorizontalSwipe(tx: tx, vx: vx)
            }
        )
    }

    private func dragMonthPage(_ tx: CGFloat) {
        guard !reduceMotion else { return }
        monthTurn.drag(by: tx, from: shownMonth, isRegular: isRegular)
    }

    // MARK: Content

    @ViewBuilder var content: some View {
        Group {
            switch mode {
            case .list:
                if isRegular {
                    padList
                } else {
                    ScrollView {
                        stackedList
                            .padding(.bottom, 170)
                            .enclosingScrollsToTop(isActive)
                    }
                    .scrollPosition($listScrollPosition)
                    .scrollIndicators(.hidden)
                }
            case .year:
                ScrollView {
                    ZStack {
                        YearGrid(year: shownMonth.year, today: model.today, busy: busyDays, isRegular: isRegular, openMonth: { m in
                            shiftPage(direction: 0) {
                                month = m
                                selected = m
                                modeRaw = Self.overviewMode.rawValue
                                collapsed = false
                            }
                        }, openDay: openDayView)
                        .id("year-\(pageSequence)")
                        .transition(pageTransition)
                    }
                    .modifier(HorizontalDragOffsetModifier(drag: drag, reduceMotion: reduceMotion))
                    .clipped()
                    .padding(.horizontal, isRegular ? 24 : 16)
                    .padding(.bottom, isRegular ? 32 : 170)
                    .enclosingScrollsToTop(isActive)
                }
                .scrollPosition($yearScrollPosition)
                .gesture(horizontalOnlySwipe)
            case .month:
                // iPad and Mac (always regular) fill the screen with a TickTick-style grid; the phone keeps the scrolling month.
                if isRegular {
                    let monthStyle: MonthGridStyle = Platform.isMac ? .mac : .pad
                    GeometryReader { geo in
                        turningMonth { shown in
                            fullHeightEventMonth(shown, availableHeight: geo.size.height, style: monthStyle)
                                .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
                        }
                    }
                    .padding(.horizontal, monthStyle == .pad ? 4 : 12)
                    .padding(.bottom, monthStyle == .pad ? 4 : 10)
                    .gesture(horizontalOnlySwipe)
                } else {
                    ScrollView {
                        turningMonth(hiddenTop: monthTurn.isAnimating ? max(0, monthScroll.y) : 0) { shown in
                            eventMonth(shown)
                        }
                        .padding(.horizontal, 8)
                        .padding(.bottom, 170)
                        .enclosingScrollsToTop(isActive)
                    }
                    .scrollPosition($monthScrollPosition)
                    .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in
                        monthScroll.y = y
                    }
                    // A page on its way over rises past the header.
                    .scrollClipDisabled(monthTurn.isAnimating)
                    .scrollDisabled(monthTurn.isAnimating)
                    .gesture(horizontalOnlySwipe)
                }
            case .week, .threeDay, .day:
                let days = rangeDays
                let timeGridMinDuration = TimeGrid.blockMinDuration(isRegular: isRegular)
                let timeGrid = cache.timeGridData(
                    tasksVersion: tasksVersion,
                    projectFilter: projectFilter,
                    pendingMove: scheduleEdits.pendingMove,
                    days: days,
                    tasks: tasks,
                    minDuration: timeGridMinDuration,
                    projectedKeys: projectedKeys
                )
                ZStack {
                    if mode == .week && weekAgendaStyle {
                        WeekAgendaGrid(
                            weekDays: days,
                            month: (days.first ?? sel).firstOfMonth,
                            selected: sel,
                            tasks: timeGrid.displayedTasks,
                            projectedKeys: timeGrid.projectedKeys,
                            today: model.today,
                            isRegular: isRegular,
                            showOwnerAvatars: showOwnerAvatars,
                            isViewerFilter: model.isViewer(projectId: projectFilter),
                            openTask: openCalendarTask,
                            tapEmpty: { d in compose(day: d, minute: nil) },
                            openDay: openDayView,
                            pickMiniDay: { d in
                                let oldWeekStart = sel.startOfWeek
                                let newWeekStart = d.startOfWeek
                                let weekChanged = newWeekStart != oldWeekStart
                                let dir = weekChanged ? (newWeekStart > oldWeekStart ? 1 : -1) : 0
                                shiftPage(direction: dir, token: Motion.page, haptic: .selection, bumpPage: weekChanged) {
                                    selected = d
                                    month = d.firstOfMonth
                                }
                            },
                            onDropTask: isRegular ? { taskId, day in dropArrangedTask(taskId, onto: day) } : nil
                        )
                        .id("week-agenda-\(pageSequence)")
                        .transition(pageTransition)
                    } else {
                        TimeGrid(days: days, tasks: timeGrid.displayedTasks, allDayItems: timeGrid.allDayItems, blocksByDay: timeGrid.blocksByDay,
                                 projectedKeys: timeGrid.projectedKeys,
                                 today: model.today, selected: sel, isRegular: isRegular,
                                 isActive: isActive,
                                 scrollResetToken: timeGridScrollReset,
                                 showOwnerAvatars: showOwnerAvatars,
                                 isViewerFilter: model.isViewer(projectId: projectFilter),
                                 dragLock: gridDragLock,
                                 openTask: openCalendarTask,
                                 tapSlot: { d, m in compose(day: d, minute: m) },
                                 createRange: { d, s, e in compose(day: d, minute: s, endMinute: e) },
                                 moveTask: { task, draft in moveTask(task, to: draft) },
                                 tapDay: openDayView,
                                 onDropTask: isRegular ? { taskId, day, startMinute in dropArrangedTask(taskId, onto: day, startMinute: startMinute) } : nil)
                            .id("\(mode.rawValue)-\(pageSequence)")
                            .transition(pageTransition)
                    }
                }
                .modifier(HorizontalDragOffsetModifier(drag: drag, reduceMotion: reduceMotion))
                .clipped()
                .gesture(horizontalOnlySwipe)
            }
        }
        .modifier(IPadCalendarPinchModifier(
            isRegular: isRegular,
            isEnabled: !gridDragLock.isActive && model.inlineCalendarTaskId == nil && CalendarProjection.canPinch(in: mode),
            canBegin: { !gridDragLock.isActive && model.inlineCalendarTaskId == nil },
            onStep: handlePinchStep
        ))
        .onChange(of: modeRaw) { oldRaw, _ in
            // Non-animated cleanup when mode changes.
            let oldMode = CalMode(rawValue: oldRaw) ?? Self.overviewMode
            let previous = CalendarProjection.Viewport(mode: oldMode, selected: sel, shownMonth: shownMonth, collapsed: collapsed)
            let aligned = previous.switchingMode(to: mode)
            if aligned.shownMonth != shownMonth { month = aligned.shownMonth }
            if aligned.selected != sel { selected = aligned.selected }
            gridDragLock.isActive = false
            monthTurn.cancel()
            drag.horizontalOffset = 0
            drag.collapseY = 0
            shiftDir = 0
            if mode != .day {
                returnModeFromDay = nil
            }
            pageSequence += 1
        }
        .onDisappear {
            gridDragLock.isActive = false
            monthTurn.cancel()
        }
    }

    /// iPad regular list mode: full-width collapsible mini-month over a hairline and an
    /// independently scrolling flat agenda.
    private var padList: some View {
        let bottomPad: CGFloat = !model.isViewer(projectId: projectFilter) ? 96 : 24
        return VStack(spacing: 0) {
            dateGrid
                .padding(.horizontal, 12)
            Rectangle()
                .fill(Palette.separator)
                .frame(height: 1)
            ScrollView {
                Group {
                    if timelineStyle {
                        timelineAgenda
                            .padding(.horizontal, 20)
                            .padding(.top, 8)
                    } else {
                        padAgenda
                    }
                }
                .padding(.bottom, bottomPad)
                .enclosingScrollsToTop(isActive)
            }
            .scrollPosition($listScrollPosition)
            .scrollIndicators(.hidden)
        }
    }

    /// Date grid above the agenda (compact phone layout).
    private var stackedList: some View {
        VStack(spacing: 12) {
            dateGrid
            if timelineStyle { timelineAgenda } else { cardAgenda }
        }
        .padding(.horizontal, 16)
    }

    var busyDays: Set<LocalDay> {
        cache.busyDays(tasksVersion: tasksVersion, projectFilter: projectFilter, year: shownMonth.year, tasks: tasks)
    }

    // MARK: 清單 — date grid

    var dateGrid: some View {
        let days = cache.gridDays(for: shownMonth)
        let dotColors = cache.dayDotColors(
            tasksVersion: tasksVersion,
            projectFilter: projectFilter,
            month: shownMonth,
            projects: model.projects,
            tasks: tasks
        )
        return CalendarDateGrid(
            days: days,
            dayDotColors: dotColors,
            shownMonth: shownMonth,
            selected: sel,
            today: model.today,
            collapsed: $collapsed,
            pageSequence: pageSequence,
            pageTransition: pageTransition,
            isRegular: isRegular,
            drag: drag,
            onSelectDay: { d in
                let monthChanged = d.month != shownMonth.month
                let dir = monthChanged ? (d > shownMonth ? 1 : -1) : shiftDir
                shiftPage(direction: dir, bumpPage: monthChanged) {
                    selected = d
                    if monthChanged {
                        month = d.firstOfMonth
                    }
                }
            },
            onHorizontalEnded: { tx, vx in
                finishHorizontalSwipe(tx: tx, vx: vx)
            }
        )
    }

    var dayItems: [TodoTask] {
        cache.dayItems(tasksVersion: tasksVersion, projectFilter: projectFilter, day: sel, tasks: tasks)
    }

    var dayTitle: String { DateText.monthDay(sel).replacingOccurrences(of: " ", with: "") + (sel == model.today ? "・今天" : "") }

    @ViewBuilder var emptyDay: some View {
        if model.isViewer(projectId: projectFilter) {
            Text("這天沒有項目").txt(14).foregroundStyle(Palette.textSecondary).frame(maxWidth: .infinity, minHeight: 64)
        } else {
            Button { compose(day: sel, minute: nil) } label: {
                Text("這天沒有項目，點這裡新增").txt(14).foregroundStyle(Palette.textSecondary).frame(maxWidth: .infinity, minHeight: 64)
            }
            .buttonStyle(.press)
        }
    }

    private var agendaContext: CalAgendaContext {
        CalAgendaContext(day: sel, member: effectiveMemberFilter, project: projectFilter, completed: showCompleted)
    }

    /// Flat agenda for iPad regular list mode (no enclosing card).
    private var padAgenda: some View {
        let items = dayItems
        return VStack(alignment: .leading, spacing: 0) {
            Text(dayTitle)
                .txt(17, .bold)
                .foregroundStyle(Palette.text)
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 8)
            Group {
                if items.isEmpty { emptyDay }
                ForEach(Array(items.enumerated()), id: \.element.occurrenceID) { index, t in
                    AgendaRow(
                        task: t,
                        day: sel,
                        separator: index > 0,
                        flatPadStyle: true,
                        showOwnerAvatar: showOwnerAvatars,
                        showProject: projectFilter == nil,
                        isProjected: isProjected(t),
                        onOpen: openCalendarTask
                    )
                    .transition(Motion.rowTransition(reduceMotion))
                }
            }
            // Switching day/filter swaps the list instantly; only same-context reloads play row transitions.
            .transaction(value: agendaContext) { $0.animation = nil }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var cardAgenda: some View {
        let items = dayItems
        return VStack(alignment: .leading, spacing: 0) {
            Text(dayTitle).txt(22, .bold).foregroundStyle(Palette.text).padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 6)
            Group {
                if items.isEmpty { emptyDay }
                ForEach(items, id: \.occurrenceID) { t in
                    AgendaRow(task: t, day: sel, showOwnerAvatar: showOwnerAvatars, showProject: projectFilter == nil, isProjected: isProjected(t), onOpen: openCalendarTask)
                        .transition(Motion.rowTransition(reduceMotion))
                }
            }
            // Switching day/filter swaps the list instantly; only same-context reloads play row transitions.
            .transaction(value: agendaContext) { $0.animation = nil }
            Spacer().frame(height: 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    var timelineAgenda: some View {
        let items = dayItems
        return VStack(alignment: .leading, spacing: 0) {
            Text(dayTitle).txt(17, .bold).foregroundStyle(Palette.text).padding(.vertical, 8)
            Group {
                if items.isEmpty { emptyDay.card(16) }
                ForEach(Array(items.enumerated()), id: \.element.occurrenceID) { i, t in
                    TimelineAgendaRow(task: t, day: sel, last: i == items.count - 1, showOwnerAvatar: showOwnerAvatars, isProjected: isProjected(t), onOpen: openCalendarTask)
                        .transition(Motion.rowTransition(reduceMotion))
                }
            }
            // Switching day/filter swaps the list instantly; only same-context reloads play row transitions.
            .transaction(value: agendaContext) { $0.animation = nil }
        }
    }

    // MARK: 月 — event bars

    /// The month grid, with the page being turned on top of the month it uncovers.
    private func turningMonth<Grid: View>(
        hiddenTop: CGFloat = 0,
        @ViewBuilder grid: (LocalDay) -> Grid
    ) -> some View {
        let turning = monthTurn.isAnimating
        let shown = turning ? (monthTurn.underMonth ?? shownMonth) : shownMonth
        return PageStack {
            grid(shown)
                .mask {
                    Rectangle().padding(.top, hiddenTop)
                }
                .allowsHitTesting(!turning)
                // Hiding and showing the same grid again leaves its days unreachable by touch in VoiceOver. Going
                // forward the grid is the month being opened, so only the old month under a backward turn hides.
                .accessibilityHidden(true, isEnabled: turning && !monthTurn.isForward)
                .id("month-\(pageSequence)-\(shown)")
                .transition(.opacity)
            if turning, let curling = monthTurn.curlingMonth {
                CurlingSheet(
                    turn: monthTurn,
                    cornerRadius: 12,
                    hiddenTop: hiddenTop,
                    paper: Palette.background,
                    sheet: grid(curling)
                )
                .id(monthTurn.transitionId)
            }
        }
    }

    private func eventMonth(_ shownMonth: LocalDay) -> some View {
        let weeks = cache.monthWeeks(
            tasksVersion: tasksVersion,
            projectFilter: projectFilter,
            month: shownMonth,
            projects: model.projects,
            tasks: tasks,
            projectedKeys: projectedKeys
        )
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(LocalDay.weekdaySymbols, id: \.self) { Text($0).txt(12).foregroundStyle(Palette.textTertiary).frame(maxWidth: .infinity) }
            }
            .padding(.bottom, 4)
            ForEach(Array(weeks.enumerated()), id: \.offset) { _, w in
                WeekRow(week: w, month: shownMonth, today: model.today, reduceMotion: reduceMotion) { d in
                    shiftPage(direction: 0) {
                        selected = d
                        modeRaw = CalMode.day.rawValue
                    }
                } open: { id in
                    openCalendarTask(id)
                } task: { id in tasks.first { $0.id == id && !isProjected($0) } }
                .equatable()
            }
        }
    }

    private func fullHeightEventMonth(_ shownMonth: LocalDay, availableHeight: CGFloat, style: MonthGridStyle) -> some View {
        let weekCount = max(1, cache.gridDays(for: shownMonth).count / 7)
        let weekdayHeaderHeight = CalendarMonthMetrics.weekdayHeaderHeight(for: style)
        let gridHeight = max(0, availableHeight - weekdayHeaderHeight)
        let cellHeight = gridHeight / CGFloat(weekCount)
        let maxLanes = CalendarMonthMetrics.maxLanes(forCellHeight: cellHeight, style: style)
        let canCreate = !model.isViewer(projectId: projectFilter)
        let weeks = cache.monthWeeks(
            tasksVersion: tasksVersion,
            projectFilter: projectFilter,
            month: shownMonth,
            projects: model.projects,
            tasks: tasks,
            maxLanes: maxLanes,
            inlineOverflow: true,
            projectedKeys: projectedKeys
        )
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(LocalDay.weekdaySymbols, id: \.self) { sym in
                    if style == .pad {
                        Text(sym)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Palette.textSecondary)
                            .frame(maxWidth: .infinity)
                    } else {
                        Text("週\(sym)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Palette.textTertiary)
                            .padding(.leading, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(height: weekdayHeaderHeight)

            VStack(spacing: 0) {
                ForEach(Array(weeks.enumerated()), id: \.offset) { _, w in
                    WeekRow(
                        week: w,
                        month: shownMonth,
                        today: model.today,
                        selected: style == .pad ? sel : nil,
                        reduceMotion: reduceMotion,
                        style: style,
                        canCreate: canCreate,
                        pick: { d in
                            if style == .pad {
                                selectMonthDay(d)
                            } else {
                                openDayView(d)
                            }
                        },
                        openDay: { d in openDayFromMonth(d) },
                        open: { id in openCalendarTask(id) },
                        task: { id in tasks.first { $0.id == id && !isProjected($0) } },
                        create: { d in
                            if canCreate { compose(day: d, minute: nil) }
                        },
                        onDropTask: { taskId, day in dropArrangedTask(taskId, onto: day) }
                    )
                    .equatable()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                if style == .mac {
                    Rectangle().strokeBorder(Palette.separator, lineWidth: 1)
                }
            }
        }
    }
}

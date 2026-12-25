import SwiftUI
import DayDoCore

/// Mac tasks tab: today's time grid in the detail column while no task is selected.
/// Rows dragged from the list onto a slot are scheduled today at that slot for one hour,
/// with the same DayDoCore rule as the calendar's 安排任務 panel.
struct MacTodayTimeline: View {
    @Environment(AppModel.self) private var model
    @AppStorage("calendarShowCompleted") private var showCompleted = true
    @State private var query = ResidentQuery<Reload, [TodoTask]>(initialValue: [])
    @State private var scheduleEdits = CalendarScheduleEdits()
    @State private var dragLock = GridDragLock()

    private struct Reload: Hashable {
        var day: LocalDay
        var completed: Bool
        var revision: Int
    }

    private var currentReload: Reload {
        Reload(day: model.today, completed: showCompleted, revision: model.revision)
    }

    var body: some View {
        let today = model.today
        let data = CalendarProjection.timeGridData(
            tasks: query.value,
            days: [today],
            pendingMove: scheduleEdits.pendingMove?.scheduleOverride,
            minDuration: TimeGrid.blockMinDuration(isRegular: true)
        )
        VStack(spacing: 0) {
            header
            TimeGrid(days: [today], tasks: data.displayedTasks, allDayItems: data.allDayItems, blocksByDay: data.blocksByDay,
                     today: today, selected: today, isRegular: true,
                     dragLock: dragLock,
                     openTask: { model.openTask($0) },
                     tapSlot: { d, m in model.openComposer(ComposeRequest(projectId: nil, day: d, minute: m)) },
                     createRange: { d, s, e in model.openComposer(ComposeRequest(projectId: nil, day: d, minute: s, endMinute: e)) },
                     moveTask: moveTask,
                     tapDay: { _ in model.tab = .calendar },
                     onDropTask: dropTask)
        }
        .background(Palette.card)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macTodayTimeline")
        .task(id: currentReload) {
            await load(currentReload)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("今天時間軸")
                .txt(15, .semibold)
                .foregroundStyle(Palette.text)
            Text("把任務拖到時段，排進今天")
                .txt(12)
                .foregroundStyle(Palette.textTertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Palette.separator).frame(height: 1)
        }
    }

    /// Auto reloads and post-write reloads share one ResidentQuery, so a superseded fetch
    /// never overwrites the result of a newer revision.
    private func load(_ key: Reload) async {
        let outcome = await query.run(activeKey: key) { key in
            // Subscriptions stay out of every "today" surface.
            try await model.api.listTasks(TaskQuery(from: key.day, to: key.day, includeCompleted: key.completed))
                .filter { !$0.isSubscription }
        }
        if case .failed(let error) = outcome {
            model.errorMessage = error.localizedDescription
        }
    }

    /// Viewer lists never get here: list rows are only draggable when editable, and the API
    /// write path rejects viewers anyway.
    private func dropTask(_ taskId: String, day: LocalDay, startMinute: Int) -> Bool {
        let schedule = TimeGridDrag.timedSlotSchedule(on: day, startMinute: startMinute, in: model.timeZone)
        scheduleEdits.assign(taskId, to: schedule, model: model) {
            await load(currentReload)
        }
        return true
    }

    private func moveTask(_ task: TodoTask, to draft: DateDraft) {
        scheduleEdits.move(task, to: draft, model: model) {
            await load(currentReload)
        }
    }
}

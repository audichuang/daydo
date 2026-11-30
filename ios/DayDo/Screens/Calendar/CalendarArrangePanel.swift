import SwiftUI
import UniformTypeIdentifiers
import DayDoCore

/// Drag payload for dropping an undated task from `CalendarArrangePanel` onto a
/// calendar month day cell or time-grid slot.
struct CalendarArrangeDragPayload: Codable, Equatable, Sendable, Transferable {
    var arrangeTaskId: String

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(for: CalendarArrangeDragPayload.self, contentType: .json)
    }
}

/// Shared right slide-in 「安排任務」 panel used by iPad regular width and Mac calendars.
/// Lists active undated tasks so they can be dragged directly onto the calendar underneath
/// without obscuring it behind a scrim.
struct CalendarArrangePanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var tasks: [TodoTask]
    var panelWidth: CGFloat
    var onClose: () -> Void

    @State private var drag = PadPanelDragState()
    @State private var dragAxis: DragAxis?
    @GestureState private var isDragging = false

    private enum DragAxis { case horizontal, vertical }

    private var cardRadius: CGFloat { Platform.isMac ? 8 : 12 }

    var body: some View {
        let dragX: CGFloat = (reduceMotion || Platform.isMac) ? 0 : drag.offset
        VStack(spacing: 0) {
            header
            Rectangle()
                .fill(Palette.separator)
                .frame(height: 1)

            if tasks.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(tasks) { task in
                            taskRow(task)
                                .transition(Motion.rowTransition(reduceMotion))
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 12)
                }
                .scrollIndicators(.hidden)
            }
        }
        .frame(width: panelWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Palette.background)
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(Palette.separator)
                .frame(width: PadPanelLayout.dividerWidth)
                .ignoresSafeArea(edges: .bottom)
        }
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Palette.separator)
                .frame(height: 1)
        }
        .shadow(color: Palette.navShadow, radius: 20, x: -4, y: 0)
        .offset(x: dragX)
        .simultaneousGesture(
            rightSwipeGesture,
            isEnabled: !Platform.isMac
        )
        .onChange(of: isDragging) { _, active in
            if !active && drag.offset != 0 {
                dragAxis = nil
                withAnimation(Motion.rowSwipe(reduceMotion)) {
                    drag.offset = 0
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("calendarArrangePanel")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text("安排任務")
                    .txt(Platform.isMac ? 15 : 17, .semibold)
                    .foregroundStyle(Palette.text)
                Text("\(tasks.count)")
                    .txt(13)
                    .foregroundStyle(Palette.textTertiary)
                    .monospacedDigit()
                    .contentTransition(reduceMotion ? .identity : .numericText())
                Spacer(minLength: 8)
                Button(action: dismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: Platform.isMac ? 13 : 15, weight: .semibold))
                        .foregroundStyle(Palette.textSecondary)
                        .frame(
                            width: Platform.isMac ? MacCalChrome.height : 44,
                            height: Platform.isMac ? MacCalChrome.height : 44
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.press)
                .hoverEffect(.highlight)
                .accessibilityLabel("關閉安排任務")
                .accessibilityIdentifier("calendarArrangeClose")
            }

            Text("拖曳任務到日曆以排定日期或時間")
                .txt(12)
                .foregroundStyle(Palette.textTertiary)
                .lineLimit(1)
        }
        .padding(.leading, 16)
        .padding(.trailing, Platform.isMac ? 10 : 6)
        .padding(.top, Platform.isMac ? 10 : 6)
        .padding(.bottom, 10)
    }

    private var emptyState: some View {
        VStack {
            Spacer(minLength: 0)
            Text("沒有未排程的任務")
                .txt(14)
                .foregroundStyle(Palette.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
                .accessibilityIdentifier("calendarArrangeEmpty")
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func taskRow(_ task: TodoTask) -> some View {
        let project = model.project(task.projectId)
        let projectName = project?.name ?? "收集箱"
        let canDrag = !model.isViewer(projectId: task.projectId)
        let payload = CalendarArrangeDragPayload(arrangeTaskId: task.id)

        return HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(task.title)
                    .txt(Platform.isMac ? 14 : 15, .medium)
                    .foregroundStyle(canDrag ? Palette.text : Palette.textSecondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                HStack(spacing: 6) {
                    ListDot(color: project?.color, size: 8)
                    Text(projectName)
                        .txt(12)
                        .foregroundStyle(Palette.textTertiary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Image(systemName: canDrag ? "line.3.horizontal" : "lock")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Palette.textTertiary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: Platform.isMac ? 40 : 44, alignment: .leading)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: cardRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                .strokeBorder(Palette.separatorSoft, lineWidth: 1)
        }
        .clipShape(RoundedRectangle(cornerRadius: cardRadius, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: cardRadius, style: .continuous))
        .opacity(canDrag ? 1 : 0.65)
        .arrangeDraggable(payload, enabled: canDrag) {
            dragPreview(title: task.title, projectColor: project?.color, projectName: projectName)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("arrangeTask.\(task.id)")
        .accessibilityLabel("\(task.title)，\(projectName)")
        .accessibilityHint(canDrag ? "拖曳到日曆以排定日期或時間" : "唯讀清單，無法拖曳")
    }

    private func dragPreview(title: String, projectColor: String?, projectName: String) -> some View {
        HStack(spacing: 8) {
            ListDot(color: projectColor, size: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .txt(14, .medium)
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                Text(projectName)
                    .txt(12)
                    .foregroundStyle(Palette.textTertiary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: 240, alignment: .leading)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Palette.separator, lineWidth: 1)
        }
    }

    private var rightSwipeGesture: some Gesture {
        DragGesture(minimumDistance: 24, coordinateSpace: .global)
            .updating($isDragging) { _, state, _ in
                state = true
            }
            .onChanged { value in
                if dragAxis == nil {
                    if value.translation.width > 0 && value.translation.width > abs(value.translation.height) * 1.2 {
                        dragAxis = .horizontal
                    } else {
                        dragAxis = .vertical
                    }
                }
                if dragAxis == .horizontal {
                    drag.offset = max(0, value.translation.width)
                }
            }
            .onEnded { value in
                let wasHorizontal = dragAxis == .horizontal
                dragAxis = nil
                guard wasHorizontal else {
                    if drag.offset != 0 {
                        withAnimation(Motion.rowSwipe(reduceMotion)) {
                            drag.offset = 0
                        }
                    }
                    return
                }
                if PadPanelLayout.shouldDismissRightPanel(
                    translationX: value.translation.width,
                    predictedEndTranslationX: value.predictedEndTranslation.width,
                    panelWidth: panelWidth
                ) {
                    dismiss()
                } else {
                    withAnimation(Motion.rowSwipe(reduceMotion)) {
                        drag.offset = 0
                    }
                }
            }
    }

    private func dismiss() {
        withAnimation(Motion.drawer(reduceMotion)) {
            onClose()
        }
    }
}

extension View {
    @ViewBuilder
    func arrangeDraggable<Preview: View>(
        _ payload: CalendarArrangeDragPayload,
        enabled: Bool,
        @ViewBuilder preview: () -> Preview
    ) -> some View {
        if enabled {
            self.draggable(payload, preview: preview)
        } else {
            self
        }
    }
}

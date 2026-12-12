import SwiftUI
import UniformTypeIdentifiers
import DayDoCore

struct SectionCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accent) private var accent
    @Environment(\.isRegularWindow) private var isRegular
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var section: TaskSection
    var scope: TaskScope
    var closed: Bool
    var toggle: () -> Void

    private func titleColor(flat: Bool = false) -> Color {
        switch section.kind {
        case .overdue: flat ? Palette.flatRowOverdue : Palette.overdue
        case .completed, .trash: flat ? Palette.flatRowSecondary : Palette.textSecondary
        default: Palette.text
        }
    }

    var isViewerScope: Bool {
        if case .project(let id) = scope { return model.isViewer(projectId: id) }
        return false
    }

    /// Inside a single list the title already names it; rows skip the list label.
    var isProjectScope: Bool {
        switch scope {
        case .project, .smart(.inbox): return true
        default: return false
        }
    }

    var body: some View {
        if isRegular {
            content
        } else {
            content
                .card(16)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    /// Mac: a flat group like a desktop list ("⌄ 今天 5"), no card around it.
    private var macHeader: some View {
        HStack(spacing: 6) {
            Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.textTertiary)
                .rotationEffect(.degrees(closed ? -90 : 0))
                .frame(width: 14)
            Text(section.title).txt(13, .semibold).foregroundStyle(titleColor())
            Text("\(section.tasks.count)")
                .txt(12)
                .foregroundStyle(Palette.textTertiary)
                .contentTransition(reduceMotion ? .identity : .numericText())
            Spacer()
            PostponeOverdueButton(section: section, isViewerScope: isViewerScope)
                .labelStyle(.titleOnly)
                .txt(12, .semibold).foregroundStyle(accent.text).buttonStyle(.press)
        }
        .padding(.horizontal, 8)
        .frame(minHeight: 28)
        .contentShape(Rectangle())
    }

    /// iPad regular width: flat section header aligned with the row checkbox edge.
    private var padHeader: some View {
        HStack(spacing: 8) {
            Text(section.title).txt(15, .semibold).foregroundStyle(titleColor(flat: true))
            Spacer()
            PostponeOverdueButton(section: section, isViewerScope: isViewerScope)
                .labelStyle(.titleOnly)
                .txt(13, .semibold)
                .foregroundStyle(Palette.flatRowAccentText(accent))
                .padding(.trailing, 6)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .buttonStyle(.press)
                .hoverEffect(.highlight)
            Text("\(section.tasks.count)")
                .txt(13)
                .monospacedDigit()
                .foregroundStyle(Palette.flatRowSecondary)
                .contentTransition(reduceMotion ? .identity : .numericText())
            Image(systemName: "chevron.down")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Palette.flatRowSecondary)
                .rotationEffect(.degrees(closed ? -90 : 0))
        }
        .padding(.horizontal, 13)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private var content: some View {
        VStack(spacing: 0) {
            Button(action: toggle) {
              if Platform.isMac {
                macHeader
              } else if isRegular {
                padHeader
              } else {
                HStack(spacing: 8) {
                    Text(section.title).txt(15, .bold).foregroundStyle(titleColor())
                    Spacer()
                    PostponeOverdueButton(section: section, isViewerScope: isViewerScope)
                        .labelStyle(.titleOnly)
                        .txt(13, .semibold).foregroundStyle(accent.text).padding(.trailing, 6).buttonStyle(.press)
                        .hoverEffect(.highlight)
                    Text("\(section.tasks.count)")
                        .txt(13)
                        .foregroundStyle(Palette.textTertiary)
                        .contentTransition(reduceMotion ? .identity : .numericText())
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.textTertiary)
                        .rotationEffect(.degrees(closed ? -90 : 0))
                }
                .padding(.leading, 16).padding(.trailing, 14)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
              }
            }
            .buttonStyle(.press(scale: 0.99, opacity: 0.92))
            .hoverEffect(.highlight)
            .accessibilityValue(closed ? "已收合" : "已展開")

            if !closed {
                let firstId = section.tasks.first?.id
                LazyVStack(spacing: 0) {
                    ForEach(section.tasks) { t in
                        TaskRow(
                            task: t,
                            separator: t.id != firstId,
                            sectionKind: section.kind,
                            sectionId: section.id,
                            inTrash: scope == .smart(.trash),
                            selectsInline: true,
                            showProject: !isProjectScope,
                            flatPadStyle: true
                        )
                        // Mac: drag a row onto the today timeline (MacTodayTimeline) to schedule it.
                        .arrangeDraggable(
                            CalendarArrangeDragPayload(arrangeTaskId: t.id),
                            enabled: Platform.isMac && scope != .smart(.trash) && !model.displaysCompleted(t) && !model.isViewer(projectId: t.projectId)
                        ) {
                            Text(t.title)
                                .txt(14, .medium)
                                .foregroundStyle(Palette.text)
                                .lineLimit(1)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(Palette.raised, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .id(TaskRowSelection(sectionId: section.id, taskId: t.id))
                        .transition(Motion.rowTransition(reduceMotion))
                    }
                }
                .transition(Motion.expandTransition(reduceMotion))
            }
        }
    }
}

struct EmptyState: View {
    @Environment(AppModel.self) private var model
    var scope: TaskScope

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: scope == .smart(.trash) ? "trash" : "checkmark.circle").font(.system(size: 30, weight: .light)).foregroundStyle(Palette.textFaint)
            Text(message).txt(15).foregroundStyle(Palette.textSecondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
        .card()
    }

    var message: String {
        switch scope {
        case .smart(.today): Platform.isMac ? "今天沒有待辦。在上方輸入框新增一項。" : "今天沒有待辦。按右下角 ＋ 新增一項。"
        case .smart(.trash): "垃圾桶是空的"
        case .smart(.completed): "還沒有完成的任務"
        default: "這裡還沒有任務"
        }
    }
}

/// The single 「全部延到今天」 control; permission lives in AppModel.canPostponeOverdue.
struct PostponeOverdueButton: View {
    @Environment(AppModel.self) private var model
    let section: TaskSection
    let isViewerScope: Bool

    var body: some View {
        if model.canPostponeOverdue(section, viewerScope: isViewerScope) {
            Button("全部延到今天", systemImage: "arrow.uturn.forward") {
                model.postponeOverdue(tasks: section.tasks)
            }
        }
    }
}

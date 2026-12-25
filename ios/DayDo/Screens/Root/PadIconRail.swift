import SwiftUI
import DayDoCore

/// Far-left touch-sized icon rail for the iPad regular-width shell.
struct PadIconRail: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let width: CGFloat = PadPanelLayout.railWidth

    var body: some View {
        VStack(spacing: 8) {
            avatarButton
                .padding(.bottom, 6)

            tabButton(
                .tasks,
                label: "任務",
                icon: "checkmark.square",
                selectedIcon: "checkmark.square.fill",
                identifier: "rail.tasks"
            )
            tabButton(
                .calendar,
                label: "日曆",
                icon: "calendar",
                identifier: "rail.calendar"
            )
            tabButton(
                .subscriptions,
                label: "訂閱",
                icon: "creditcard",
                selectedIcon: "creditcard.fill",
                identifier: "rail.subscriptions"
            )
            tabButton(
                .search,
                label: "搜尋",
                icon: "magnifyingglass",
                identifier: "rail.search"
            )

            Spacer(minLength: 0)

            syncButton

            tabButton(
                .settings,
                label: "設定",
                icon: "gearshape",
                selectedIcon: "gearshape.fill",
                identifier: "rail.settings"
            )
        }
        .padding(.top, 10)
        .padding(.bottom, 12)
        .frame(width: Self.width)
        .frame(maxHeight: .infinity)
        .background(Palette.card.ignoresSafeArea())
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(Palette.separator)
                .frame(width: 1)
                .ignoresSafeArea()
        }
    }

    private var avatarButton: some View {
        let selected = model.tab == .settings
        return Button {
            model.tab = .settings
        } label: {
            AvatarView(member: model.me, size: 32, fallbackColor: accent.hex)
                .overlay {
                    Circle()
                        .strokeBorder(selected ? accent.color : .clear, lineWidth: 2)
                }
                .frame(width: 44, height: 44)
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.press(scale: 0.94, opacity: 0.9))
        .hoverEffect(.highlight)
        .accessibilityLabel("帳號與設定")
        .accessibilityIdentifier("rail.avatar")
    }

    private func tabButton(
        _ tab: MainTab,
        label: String,
        icon: String,
        selectedIcon: String? = nil,
        identifier: String
    ) -> some View {
        let on = model.tab == tab
        return Button {
            // Entering search does not focus the field: the software keyboard would cover the suggestions.
            model.tab = tab
        } label: {
            Image(systemName: on ? (selectedIcon ?? icon) : icon)
                .font(.system(size: 22, weight: on ? .semibold : .regular))
                .foregroundStyle(on ? accent.text : Palette.textSecondary)
                .frame(width: 44, height: 44)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(on ? accent.soft : .clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.press(scale: 0.94, opacity: 0.9))
        .hoverEffect(.highlight)
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }

    private var syncButton: some View {
        let syncing = model.isSyncing
        return Button {
            model.triggerSyncNow()
        } label: {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 22, weight: .regular))
                .symbolEffect(.rotate, isActive: syncing && !reduceMotion)
                .foregroundStyle(Palette.textSecondary)
                .opacity(syncing ? 0.55 : 1)
                .frame(width: 44, height: 44)
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.press(scale: 0.94, opacity: 0.9))
        .hoverEffect(.highlight)
        .accessibilityLabel(syncing ? "正在同步" : "立即同步")
        .accessibilityIdentifier("rail.sync")
    }
}

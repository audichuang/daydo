import SwiftUI
import DayDoCore

/// Mac calendar sidebar (desktop calendar layout): a mini month to jump to any day and
/// the list filter as always-visible rows instead of a submenu.
struct CalendarMacSidebar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var shownMonth: LocalDay
    var selected: LocalDay
    var dayDotColors: [LocalDay: [String]]
    @Binding var projectFilter: String?
    var openMonth: (LocalDay) -> Void
    var openDay: (LocalDay) -> Void

    private static let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                miniMonth
                VStack(alignment: .leading, spacing: 1) {
                    Text("清單").txt(12, .semibold).foregroundStyle(Palette.textTertiary)
                        .padding(.leading, 8).padding(.bottom, 4)
                    macFilterRow(id: nil, name: "全部清單", color: nil)
                    ForEach(model.projects) { p in
                        macFilterRow(id: p.id, name: p.name, color: p.color)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 16)
            .padding(.bottom, 20)
        }
        .scrollIndicators(.hidden)
        .frame(width: MacWorkspaceLayout.calendarSidebarWidth)
    }

    /// Same day cell as the iPhone date grid (selected = accent fill, today = todayFill, dots
    /// under busy days) at sidebar size; out-of-month days stay blank.
    private var miniMonth: some View {
        let first = shownMonth.firstOfMonth
        let isCurrentMonth = first.month == model.today.month && first.year == model.today.year
        return VStack(alignment: .leading, spacing: 4) {
            Button { openMonth(first) } label: {
                Text("\(first.month)月").txt(17, .bold).foregroundStyle(isCurrentMonth ? accent.text : Palette.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.press)
            .hoverEffect(.highlight)
            .accessibilityLabel(Text(verbatim: "\(first.year) 年 \(first.month) 月"))

            HStack(spacing: 0) {
                ForEach(LocalDay.weekdaySymbols, id: \.self) { w in
                    Text(w).txt(11).foregroundStyle(Palette.textTertiary).frame(maxWidth: .infinity, minHeight: 16)
                }
            }
            .accessibilityHidden(true)

            LazyVGrid(columns: Self.columns, spacing: 0) {
                ForEach(MonthLayout.gridDays(for: first), id: \.self) { d in
                    if d.month == first.month {
                        CalendarDayCell(
                            day: d,
                            isSelected: d == selected,
                            isToday: d == model.today,
                            metrics: .macSidebar,
                            dotColors: dayDotColors[d] ?? [],
                            reduceMotion: reduceMotion,
                            onTap: { openDay(d) }
                        )
                        .equatable()
                        .accessibilityIdentifier("yearDay.\(d)")
                    } else {
                        Color.clear.frame(height: CalendarDayCell.Metrics.macSidebar.rowHeight)
                    }
                }
            }
        }
    }

    private func macFilterRow(id: String?, name: String, color: String?) -> some View {
        let on = projectFilter == id
        return Button {
            projectFilter = id
        } label: {
            HStack(spacing: 8) {
                if id == nil {
                    Image(systemName: "tray.full").font(.system(size: 12)).foregroundStyle(Palette.textSecondary).frame(width: 12)
                } else {
                    ListDot(color: color, size: 9).frame(width: 12)
                }
                Text(name).txt(13, on ? .semibold : .regular).foregroundStyle(on ? Palette.text : Palette.textBody).lineLimit(1)
                Spacer(minLength: 4)
                if on {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(accent.text)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(on ? Palette.navSelection : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

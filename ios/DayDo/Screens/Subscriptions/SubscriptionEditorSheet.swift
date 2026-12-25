import SwiftUI
import UIKit
import DayDoCore

/// Prefill payload used when resuming a stopped subscription that skipped billing periods,
/// preserving the stopped record as history and creating a new subscription starting today.
struct SubscriptionEditorPrefill: Hashable, Sendable {
    var title: String
    var amount: String
    var currency: String
    var icon: SubscriptionIcon?
    var repeatRule: String
    var firstChargeDay: LocalDay
    var reminders: [String]
    var projectId: String?
    var note: String
    var resumedFromStoppedNotice: Bool = false
}

enum SubscriptionEditorRequest: Identifiable, Hashable, Sendable {
    case create(prefill: SubscriptionEditorPrefill? = nil)
    case edit(taskId: String)

    var id: String {
        switch self {
        case .create(let prefill):
            return "create:\(prefill?.title ?? ""):\(prefill?.firstChargeDay.description ?? "")"
        case .edit(let taskId):
            return "edit:\(taskId)"
        }
    }
}

/// Create or edit a subscription task: icon picker + App Store auto-suggest, name, amount,
/// currency (remembering last used), cycle (preserving unlisted stored cycles), first charge date,
/// all-day reminder trigger, writable list, note, stop/resume, and delete with confirmation.
struct SubscriptionEditorSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accent) private var accent
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isRegularWindow) private var isRegular
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale

    var request: SubscriptionEditorRequest
    var searchService: any AppStoreIconSearching = AppStoreIconSearchFactory.makeDefault()

    private static let lastCurrencyKey = "lastSubscriptionCurrency"

    private struct ReminderOption: Hashable {
        let label: String
        let trigger: String?
    }

    private static let reminderOptions: [ReminderOption] = [
        ReminderOption(label: "不提醒", trigger: nil),
        ReminderOption(label: "當天", trigger: Reminder(offsetSeconds: 9 * 3600).trigger),
        ReminderOption(label: "前 1 天", trigger: Reminder(offsetSeconds: -15 * 3600).trigger),
        ReminderOption(label: "前 3 天", trigger: Reminder(offsetSeconds: -3 * 86400 + 9 * 3600).trigger),
        ReminderOption(label: "前 7 天", trigger: Reminder(offsetSeconds: -7 * 86400 + 9 * 3600).trigger),
    ]

    @State private var loadedTask: TodoTask?
    @State private var isCreatingNew = true
    @State private var showResumedHistoryBanner = false
    @State private var didLoad = false

    @State private var title = ""
    @State private var amountText = ""
    @State private var currency = "TWD"
    @State private var icon: SubscriptionIcon?
    @State private var repeatRule = SubscriptionSchedule.CyclePreset.monthly.rrule
    @State private var firstChargeDay = LocalDay(year: 2026, month: 1, day: 1)
    @State private var pickerMonth = LocalDay(year: 2026, month: 1, day: 1)
    @State private var showDatePicker = false
    @State private var reminderTrigger: String? = nil
    @State private var extraStoredReminders: [String] = []
    @State private var projectId: String?
    @State private var note = ""

    // Baseline values for dirty detection and minimal-patch saving.
    @State private var baseTitle = ""
    @State private var baseAmount = ""
    @State private var baseCurrency = "TWD"
    @State private var baseIcon: SubscriptionIcon?
    @State private var baseRepeatRule = SubscriptionSchedule.CyclePreset.monthly.rrule
    @State private var baseFirstChargeDay = LocalDay(year: 2026, month: 1, day: 1)
    @State private var baseReminders: [String] = []
    @State private var baseProjectId: String?
    @State private var baseNote = ""

    // App Store auto-suggest state.
    @State private var userChoseIcon = false
    @State private var suggestions: [AppStoreAppResult] = []
    @State private var suggestionPreviews: [Int: UIImage] = [:]
    @State private var suggestionError = false
    @State private var suggestTask: Task<Void, Never>?
    @State private var iconTask: Task<Void, Never>?
    @State private var isFetchingIcon = false
    @State private var iconFetchFailed = false

    @State private var showIconPicker = false
    @State private var confirmDiscard = false
    @State private var confirmDelete = false
    @State private var isSaving = false
    @State private var validationMessage: String?

    private var isTrashed: Bool { loadedTask?.deletedAt != nil }

    private var isViewer: Bool {
        guard !isCreatingNew, let task = loadedTask else { return false }
        return model.isViewer(projectId: task.projectId)
    }

    private var isReadOnly: Bool { isViewer || isTrashed }

    private var isStopped: Bool {
        guard !isCreatingNew, let rrule = loadedTask?.repeat else { return false }
        return SubscriptionSchedule.isStopped(rrule, on: model.today)
    }

    private var currentReminders: [String] {
        var out: [String] = []
        if let trigger = reminderTrigger {
            out.append(trigger)
        }
        out.append(contentsOf: extraStoredReminders)
        return out
    }

    private var parsedAmount: String? {
        SubscriptionSchedule.parseAmount(amountText, locale: locale)
    }

    private var trimmedTitle: String {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isBusy: Bool { isSaving || isFetchingIcon }

    private var canSave: Bool {
        !isReadOnly && !isBusy && !trimmedTitle.isEmpty && parsedAmount != nil
    }

    private var dirty: Bool {
        guard didLoad, !isReadOnly else { return false }
        if isCreatingNew {
            return !trimmedTitle.isEmpty
                || !amountText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || icon != baseIcon
                || !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || showResumedHistoryBanner
        }
        let normalizedAmount = parsedAmount ?? amountText.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedTitle != baseTitle
            || normalizedAmount != baseAmount
            || currency != baseCurrency
            || icon != baseIcon
            || repeatRule != baseRepeatRule
            || firstChargeDay != baseFirstChargeDay
            || currentReminders != baseReminders
            || projectId != baseProjectId
            || note != baseNote
    }

    private var currencyChoices: [(code: String, name: String)] {
        var list = SubscriptionSchedule.commonCurrencies
        if !list.contains(where: { $0.code == currency }) {
            list.append((currency, currency))
        }
        return list
    }

    private var currentReminderLabel: String {
        guard let trigger = reminderTrigger else { return "不提醒" }
        if let preset = Self.reminderOptions.first(where: { $0.trigger == trigger }) {
            return preset.label
        }
        return Reminder(trigger: trigger)?.label(allDay: true) ?? trigger
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if isReadOnly {
                        Text(isTrashed ? "這個訂閱在垃圾桶裡，還原後才能編輯。" : "這個訂閱屬於唯讀共享清單，僅供檢視。")
                            .txt(13)
                            .foregroundStyle(Palette.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .card(12, color: Palette.raised)
                    }

                    if showResumedHistoryBanner {
                        Text("已保留原停訂紀錄作為歷史，以下會建立從今天開始扣款的新訂閱。")
                            .txt(13)
                            .foregroundStyle(accent.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(accent.soft))
                            .accessibilityIdentifier("subEditor.resumedNotice")
                    }

                    iconHeroSection
                    basicInfoCard
                    scheduleCard
                    organizationCard

                    if let validationMessage {
                        Text(validationMessage)
                            .txt(13)
                            .foregroundStyle(Palette.danger)
                            .padding(.horizontal, 4)
                    }

                    if !isCreatingNew, let task = loadedTask, !isViewer {
                        Group {
                            if isTrashed {
                                trashActions(task)
                            } else {
                                managementActions
                            }
                        }
                        .disabled(isBusy)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 36)
            }
            .scrollDismissesKeyboard(.interactively)
            .accessibilityIdentifier("subEditor.scroll")
        }
        .background(Palette.card)
        .adaptiveSheet(detents: [.large], macSize: CGSize(width: 460, height: 640))
        .interactiveDismissDisabled(dirty && !isReadOnly)
        .confirmationDialog("放棄尚未儲存的變更？", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("放棄變更", role: .destructive) { dismiss() }
            Button("繼續編輯", role: .cancel) {}
        }
        .confirmationDialog(
            isTrashed
                ? "永久刪除訂閱「\(loadedTask?.title ?? trimmedTitle)」？刪除後無法復原。"
                : "刪除訂閱「\(loadedTask?.title ?? trimmedTitle)」？它會移到垃圾桶。",
            isPresented: $confirmDelete,
            titleVisibility: .visible
        ) {
            Button(isTrashed ? "永久刪除" : "刪除訂閱", role: .destructive) {
                deleteCurrent()
            }
        }
        .sheet(isPresented: $showIconPicker) {
            SubscriptionIconPickerView(
                initialQuery: trimmedTitle,
                currentIcon: icon,
                titleFallback: trimmedTitle,
                searchService: searchService
            ) { picked in
                iconTask?.cancel()
                isFetchingIcon = false
                iconFetchFailed = false
                userChoseIcon = true
                icon = picked
            }
        }
        .task {
            await loadInitialState()
        }
        .onDisappear {
            suggestTask?.cancel()
            iconTask?.cancel()
        }
        .onChange(of: title) { _, next in
            guard didLoad, !isReadOnly else { return }
            scheduleAutoSuggest(for: next)
        }
    }

    private var headerBar: some View {
        HStack {
            PillButton(title: isReadOnly ? "關閉" : "取消") {
                if dirty && !isReadOnly {
                    confirmDiscard = true
                } else {
                    dismiss()
                }
            }
            .accessibilityIdentifier("subEditor.cancel")

            Spacer()

            Text(isCreatingNew ? "新增訂閱" : (isReadOnly ? "訂閱詳情" : "編輯訂閱"))
                .txt(17, .bold)
                .foregroundStyle(Palette.text)

            Spacer()

            if isReadOnly {
                Color.clear.frame(width: 64, height: 38)
            } else {
                PillButton(title: "儲存", kind: canSave ? .primary : .disabled) {
                    save()
                }
                .accessibilityIdentifier("subEditor.save")
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 16)
        .frame(height: 68)
    }

    private var iconHeroSection: some View {
        VStack(spacing: 10) {
            Button {
                showIconPicker = true
            } label: {
                ZStack(alignment: .bottomTrailing) {
                    SubscriptionIconView(
                        icon: icon,
                        title: trimmedTitle.isEmpty ? "訂" : trimmedTitle,
                        size: SubscriptionMetrics.editorIconSize,
                        shadow: true
                    )
                    .overlay {
                        if isFetchingIcon { ProgressView() }
                    }
                    if !isReadOnly {
                        Image(systemName: "pencil")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(accent.onAccent)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(accent.color))
                            .overlay(Circle().strokeBorder(Palette.card, lineWidth: 2))
                            .offset(x: 4, y: 4)
                    }
                }
                .padding(4)
            }
            .buttonStyle(.press)
            .hoverEffect(.highlight)
            .disabled(isReadOnly)
            .accessibilityLabel("選擇服務圖示")
            .accessibilityIdentifier("subEditor.iconButton")

            if !isReadOnly && !suggestions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(suggestions.prefix(6)) { item in
                            Button {
                                pickSuggestedResult(item)
                            } label: {
                                HStack(spacing: 6) {
                                    suggestionThumbnail(item)
                                    Text(item.name)
                                        .txt(12, .medium)
                                        .foregroundStyle(Palette.textBody)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(Palette.raised))
                                .overlay(Capsule().strokeBorder(Palette.separatorSoft, lineWidth: 1))
                            }
                            .buttonStyle(.press)
                            .hoverEffect(.highlight)
                            .accessibilityIdentifier("subEditor.suggest.\(item.name)")
                        }
                    }
                    .padding(.horizontal, 2)
                }
            } else if !isReadOnly && suggestionError {
                HStack(spacing: 8) {
                    Text("找不到圖示建議")
                        .txt(12)
                        .foregroundStyle(Palette.textTertiary)
                    Button("重試") {
                        scheduleAutoSuggest(for: title, immediate: true)
                    }
                    .txt(12, .semibold)
                    .foregroundStyle(accent.text)
                    .buttonStyle(.press)
                }
            }
            if iconFetchFailed {
                Text("圖示下載失敗，請再選一次")
                    .txt(12)
                    .foregroundStyle(Palette.danger)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
    }

    @ViewBuilder
    private func suggestionThumbnail(_ item: AppStoreAppResult) -> some View {
        let size: CGFloat = 22
        let shape = RoundedRectangle(cornerRadius: (size * SubscriptionMetrics.iconCornerRatio).rounded(), style: .continuous)
        if let img = suggestionPreviews[item.id] {
            Image(uiImage: img)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(shape)
        } else {
            shape
                .fill(Palette.control)
                .frame(width: size, height: size)
                .task(id: item.id) {
                    if let img = await searchService.fetchPreviewImage(for: item), !Task.isCancelled {
                        suggestionPreviews[item.id] = img
                    }
                }
        }
    }

    private var basicInfoCard: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("名稱")
                    .txt(15)
                    .foregroundStyle(Palette.textSecondary)
                    .frame(width: 56, alignment: .leading)
                TextField("服務名稱（例如 Spotify）", text: $title)
                    .txt(15, .medium)
                    .foregroundStyle(Palette.text)
                    .disabled(isReadOnly)
                    .accessibilityIdentifier("subEditor.nameField")
            }
            .frame(minHeight: 50)

            Rectangle().fill(Palette.separatorSoft).frame(height: 1)

            HStack(spacing: 10) {
                Text("金額")
                    .txt(15)
                    .foregroundStyle(Palette.textSecondary)
                    .frame(width: 56, alignment: .leading)
                TextField("0", text: $amountText)
                    .txt(15, .medium)
                    .monospacedDigit()
                    .foregroundStyle(Palette.text)
                    .keyboardType(isRegular ? .default : .decimalPad)
                    .disabled(isReadOnly)
                    .accessibilityIdentifier("subEditor.amountField")

                if isReadOnly {
                    Text(currency)
                        .txt(14, .semibold)
                        .foregroundStyle(Palette.textSecondary)
                } else {
                    Menu {
                        ForEach(currencyChoices, id: \.code) { item in
                            Button {
                                currency = item.code
                            } label: {
                                if currency == item.code {
                                    Label(item.name, systemImage: "checkmark")
                                } else {
                                    Text(item.name)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(currency)
                                .txt(14, .semibold)
                                .foregroundStyle(Palette.text)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Palette.textTertiary)
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 32)
                        .background(Capsule().fill(Palette.control))
                    }
                    .plainMenuOnMac()
                    .accessibilityLabel("幣別：\(currency)")
                    .accessibilityIdentifier("subEditor.currencyMenu")
                }
            }
            .frame(minHeight: 50)
        }
        .padding(.horizontal, 14)
        .card(16, color: Palette.raised)
    }

    private var scheduleCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader(title: "扣款週期")
            VStack(spacing: 0) {
                if isReadOnly {
                    rowDisplay("週期", value: SubscriptionSchedule.cycleLabel(for: repeatRule))
                } else {
                    Menu {
                        if SubscriptionSchedule.cyclePreset(for: repeatRule) == nil {
                            Button {
                                // Keep the unlisted stored cycle selected.
                            } label: {
                                Label(SubscriptionSchedule.cycleLabel(for: repeatRule), systemImage: "checkmark")
                            }
                            Divider()
                        }
                        ForEach(SubscriptionSchedule.CyclePreset.allCases) { preset in
                            Button {
                                repeatRule = SubscriptionSchedule.rrulePreservingUntil(
                                    from: isCreatingNew ? nil : repeatRule,
                                    replacingWith: preset.rrule
                                )
                            } label: {
                                if SubscriptionSchedule.cyclePreset(for: repeatRule) == preset {
                                    Label(preset.label, systemImage: "checkmark")
                                } else {
                                    Text(preset.label)
                                }
                            }
                        }
                    } label: {
                        rowDisplay("週期", value: SubscriptionSchedule.cycleLabel(for: repeatRule), showChevron: true)
                    }
                    .plainMenuOnMac()
                    .accessibilityIdentifier("subEditor.cycleMenu")
                }

                Rectangle().fill(Palette.separatorSoft).frame(height: 1)

                Button {
                    guard !isReadOnly else { return }
                    withAnimation(Motion.toggle(reduceMotion)) {
                        showDatePicker.toggle()
                        pickerMonth = firstChargeDay.firstOfMonth
                    }
                } label: {
                    rowDisplay(
                        "首次扣款日",
                        value: "\(firstChargeDay.year)年\(firstChargeDay.month)月\(firstChargeDay.day)日",
                        showChevron: !isReadOnly
                    )
                }
                .buttonStyle(.plain)
                .disabled(isReadOnly)
                .accessibilityIdentifier("subEditor.firstChargeButton")

                if showDatePicker && !isReadOnly {
                    MonthPicker(month: $pickerMonth, selected: firstChargeDay, today: model.today) { picked in
                        firstChargeDay = picked
                        withAnimation(Motion.toggle(reduceMotion)) {
                            showDatePicker = false
                        }
                    }
                    .padding(.vertical, 8)
                }

                Rectangle().fill(Palette.separatorSoft).frame(height: 1)

                if isReadOnly {
                    rowDisplay("提醒", value: currentReminderLabel, last: true)
                } else {
                    Menu {
                        if let current = reminderTrigger,
                           !Self.reminderOptions.contains(where: { $0.trigger == current }) {
                            Button {
                                // Keep unlisted stored reminder trigger.
                            } label: {
                                Label(currentReminderLabel, systemImage: "checkmark")
                            }
                            Divider()
                        }
                        ForEach(Self.reminderOptions, id: \.label) { opt in
                            Button {
                                reminderTrigger = opt.trigger
                                if opt.trigger == nil {
                                    extraStoredReminders = []
                                }
                            } label: {
                                if reminderTrigger == opt.trigger {
                                    Label(opt.label, systemImage: "checkmark")
                                } else {
                                    Text(opt.label)
                                }
                            }
                        }
                    } label: {
                        rowDisplay("提醒", value: currentReminderLabel, showChevron: true, last: true)
                    }
                    .plainMenuOnMac()
                    .accessibilityIdentifier("subEditor.reminderMenu")
                }
            }
            .padding(.horizontal, 14)
            .card(16, color: Palette.raised)
        }
    }

    private var organizationCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader(title: "清單與備註")
            VStack(spacing: 0) {
                let currentListName = model.project(projectId)?.name ?? "收件匣"
                if isReadOnly {
                    rowDisplay("清單", value: currentListName)
                } else {
                    Menu {
                        ForEach(model.editableProjects) { project in
                            Button {
                                projectId = project.id
                            } label: {
                                if projectId == project.id {
                                    Label(project.name, systemImage: "checkmark")
                                } else {
                                    Text(project.name)
                                }
                            }
                        }
                    } label: {
                        rowDisplay("清單", value: currentListName, showChevron: true)
                    }
                    .plainMenuOnMac()
                    .accessibilityIdentifier("subEditor.listMenu")
                }

                Rectangle().fill(Palette.separatorSoft).frame(height: 1)

                TextField("備註（方案、帳號或取消提醒）", text: $note, axis: .vertical)
                    .txt(15)
                    .foregroundStyle(Palette.text)
                    .lineLimit(3...6)
                    .disabled(isReadOnly)
                    .padding(.vertical, 12)
                    .accessibilityIdentifier("subEditor.noteField")
            }
            .padding(.horizontal, 14)
            .card(16, color: Palette.raised)
        }
    }

    private func trashActions(_ task: TodoTask) -> some View {
        VStack(spacing: 8) {
            Button {
                isSaving = true
                Task {
                    defer { isSaving = false }
                    if await model.restoreTask(id: task.id) { dismiss() }
                }
            } label: {
                Text("還原訂閱")
                    .txt(15, .semibold)
                    .foregroundStyle(accent.text)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .card(12, color: Palette.raised)
            }
            .buttonStyle(.press)
            .hoverEffect(.highlight)
            .accessibilityIdentifier("subEditor.restoreButton")

            Button {
                confirmDelete = true
            } label: {
                Text("永久刪除")
                    .txt(15, .semibold)
                    .foregroundStyle(Palette.danger)
                    .frame(maxWidth: .infinity, minHeight: 46)
            }
            .buttonStyle(.press)
            .hoverEffect(.highlight)
            .accessibilityIdentifier("subEditor.purgeButton")
        }
        .padding(.top, 4)
    }

    private var managementActions: some View {
        VStack(spacing: 8) {
            if isStopped {
                Button {
                    resumeSubscription()
                } label: {
                    Text("恢復訂閱")
                        .txt(15, .semibold)
                        .foregroundStyle(accent.text)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .card(12, color: Palette.raised)
                }
                .buttonStyle(.press)
                .hoverEffect(.highlight)
                .accessibilityIdentifier("subEditor.resumeButton")
            } else {
                Button {
                    stopSubscription()
                } label: {
                    Text("停訂")
                        .txt(15, .semibold)
                        .foregroundStyle(Palette.text)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .card(12, color: Palette.raised)
                }
                .buttonStyle(.press)
                .hoverEffect(.highlight)
                .accessibilityIdentifier("subEditor.stopButton")
            }

            Button {
                confirmDelete = true
            } label: {
                Text("刪除訂閱")
                    .txt(15, .semibold)
                    .foregroundStyle(Palette.danger)
                    .frame(maxWidth: .infinity, minHeight: 46)
            }
            .buttonStyle(.press)
            .hoverEffect(.highlight)
            .accessibilityIdentifier("subEditor.deleteButton")
        }
        .padding(.top, 4)
    }

    private func rowDisplay(_ label: String, value: String, showChevron: Bool = false, last: Bool = false) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .txt(15)
                .foregroundStyle(Palette.text)
            Spacer()
            Text(value)
                .txt(14)
                .foregroundStyle(Palette.textSecondary)
                .lineLimit(1)
            if showChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.textTertiary)
            }
        }
        .frame(minHeight: 50)
        .contentShape(Rectangle())
    }

    private func loadInitialState() async {
        guard !didLoad else { return }
        switch request {
        case .create(let prefill):
            isCreatingNew = true
            let savedCurrency = model.defaults.string(forKey: Self.lastCurrencyKey) ?? "TWD"
            if let prefill {
                apply(prefill)
            } else {
                currency = savedCurrency
                firstChargeDay = model.today
                pickerMonth = model.today.firstOfMonth
                repeatRule = SubscriptionSchedule.CyclePreset.monthly.rrule
                projectId = model.inbox?.id ?? model.editableProjects.first?.id
            }
            captureBaseline()
            didLoad = true

        case .edit(let taskId):
            guard let task = try? await model.api.getTask(id: taskId),
                  let sub = task.subscription else {
                dismiss()
                return
            }
            isCreatingNew = false
            loadedTask = task
            title = task.title
            amountText = SubscriptionSchedule.amountInputText(sub.amount, locale: locale)
            currency = sub.currency
            icon = sub.icon
            userChoseIcon = sub.icon != nil
            repeatRule = task.repeat ?? SubscriptionSchedule.CyclePreset.monthly.rrule
            let start = task.schedule?.startDay ?? model.today
            firstChargeDay = start
            pickerMonth = start.firstOfMonth
            reminderTrigger = task.reminders.first
            extraStoredReminders = Array(task.reminders.dropFirst())
            projectId = task.projectId
            note = task.content
            captureBaseline()
            didLoad = true
        }
    }

    private func apply(_ prefill: SubscriptionEditorPrefill) {
        title = prefill.title
        amountText = SubscriptionSchedule.amountInputText(prefill.amount, locale: locale)
        currency = prefill.currency
        icon = prefill.icon
        userChoseIcon = prefill.icon != nil
        repeatRule = prefill.repeatRule
        firstChargeDay = prefill.firstChargeDay
        pickerMonth = prefill.firstChargeDay.firstOfMonth
        reminderTrigger = prefill.reminders.first
        extraStoredReminders = Array(prefill.reminders.dropFirst())
        projectId = prefill.projectId ?? model.inbox?.id ?? model.editableProjects.first?.id
        note = prefill.note
        showResumedHistoryBanner = prefill.resumedFromStoppedNotice
    }

    private func captureBaseline() {
        baseTitle = trimmedTitle
        baseAmount = parsedAmount ?? amountText.trimmingCharacters(in: .whitespacesAndNewlines)
        baseCurrency = currency
        baseIcon = icon
        baseRepeatRule = repeatRule
        baseFirstChargeDay = firstChargeDay
        baseReminders = currentReminders
        baseProjectId = projectId
        baseNote = note
    }

    private func scheduleAutoSuggest(for rawTitle: String, immediate: Bool = false) {
        suggestTask?.cancel()
        // Only a new subscription is given an icon unasked, and that icon belongs to the name it was found for.
        let picksIcon = isCreatingNew && !userChoseIcon
        if picksIcon { icon = nil }
        let q = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        // Loading fills the name in too; that is not the user asking for suggestions.
        guard q.count >= 2, q != baseTitle else {
            clearSuggestions()
            return
        }
        suggestTask = Task {
            if !immediate {
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
            }
            clearSuggestions()
            do {
                let items = try await searchService.search(term: q)
                guard !Task.isCancelled else { return }
                suggestions = items
                if picksIcon, let first = items.first,
                   let encoded = try? await searchService.fetchEncodedIcon(for: first),
                   !Task.isCancelled,
                   !userChoseIcon {
                    icon = .image(encoded)
                }
            } catch {
                guard !Task.isCancelled else { return }
                suggestionError = true
            }
        }
    }

    private func clearSuggestions() {
        suggestions = []
        suggestionPreviews = [:]
        suggestionError = false
    }

    private func pickSuggestedResult(_ item: AppStoreAppResult) {
        let hadChosen = userChoseIcon
        userChoseIcon = true
        iconFetchFailed = false
        isFetchingIcon = true
        iconTask?.cancel()
        iconTask = Task {
            let encoded = try? await searchService.fetchEncodedIcon(for: item)
            guard !Task.isCancelled else { return }
            isFetchingIcon = false
            if let encoded {
                icon = .image(encoded)
            } else {
                userChoseIcon = hadChosen
                iconFetchFailed = true
            }
        }
    }

    /// Amount in stored form, or nil after telling the user which field to fix.
    private func validatedAmount() -> String? {
        validationMessage = nil
        guard !trimmedTitle.isEmpty else {
            validationMessage = "請輸入服務名稱"
            return nil
        }
        guard let amount = parsedAmount else {
            validationMessage = "請輸入有效金額"
            return nil
        }
        return amount
    }

    /// Only what was edited here, so a change synced in meanwhile is not written back.
    private func editedFields(of id: String, amount: String) -> UpdateTaskInput {
        var patch = UpdateTaskInput(taskId: id)
        if trimmedTitle != baseTitle { patch.title = trimmedTitle }
        if note != baseNote { patch.content = note }
        if let projectId, projectId != baseProjectId { patch.projectId = projectId }
        if firstChargeDay != baseFirstChargeDay { patch.schedule = .set(.allDay(firstChargeDay)) }
        if repeatRule != baseRepeatRule { patch.repeat = .set(repeatRule) }
        if currentReminders != baseReminders { patch.reminders = currentReminders }
        let sub = Subscription(amount: amount, currency: currency, icon: icon)
        if sub != Subscription(amount: baseAmount, currency: baseCurrency, icon: baseIcon) {
            patch.subscription = .set(sub)
        }
        return patch
    }

    private func save() {
        guard !isReadOnly, !isBusy, let amount = validatedAmount() else { return }
        if let id = loadedTask?.id {
            let patch = editedFields(of: id, amount: amount)
            guard patch != UpdateTaskInput(taskId: id) else {
                dismiss()
                return
            }
            write { await model.perform { try await $0.updateTask(patch) } != nil }
        } else {
            let input = CreateTaskInput(
                projectId: projectId ?? model.inbox?.id ?? model.editableProjects.first?.id,
                title: trimmedTitle,
                content: note,
                schedule: .allDay(firstChargeDay),
                reminders: currentReminders,
                repeat: repeatRule,
                subscription: Subscription(amount: amount, currency: currency, icon: icon)
            )
            write { await model.createSubscription(input) != nil }
        }
    }

    /// Runs one write at a time and closes the editor when it succeeds.
    private func write(_ work: @escaping @MainActor () async -> Bool) {
        isSaving = true
        Task {
            defer { isSaving = false }
            if await work() {
                model.defaults.set(currency, forKey: Self.lastCurrencyKey)
                dismiss()
            }
        }
    }

    private func stopSubscription() {
        guard !isBusy, let id = loadedTask?.id, let amount = validatedAmount() else { return }
        let edits = editedFields(of: id, amount: amount)
        write { await model.stopSubscription(edits) }
    }

    private func resumeSubscription() {
        guard !isBusy, let id = loadedTask?.id, let amount = validatedAmount() else { return }
        let edits = editedFields(of: id, amount: amount)
        write {
            switch await model.resumeSubscription(edits) {
            case .resumed:
                return true
            case .failed:
                return false
            case .needsNew(let prefill):
                loadedTask = nil
                isCreatingNew = true
                apply(prefill)
                captureBaseline()
                return false
            }
        }
    }

    private func deleteCurrent() {
        guard !isBusy, let id = loadedTask?.id else { return }
        let purges = isTrashed
        isSaving = true
        Task {
            defer { isSaving = false }
            if purges {
                await model.purgeTask(id: id)
                dismiss()
            } else if await model.deleteTask(id: id) {
                dismiss()
            }
        }
    }
}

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

    @State private var showIconPicker = false
    @State private var confirmDiscard = false
    @State private var confirmDelete = false
    @State private var isSaving = false
    @State private var validationMessage: String?

    private var isViewer: Bool {
        guard !isCreatingNew, let task = loadedTask else { return false }
        return model.isViewer(projectId: task.projectId)
    }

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

    private var canSave: Bool {
        !isViewer && !isSaving && !trimmedTitle.isEmpty && parsedAmount != nil
    }

    private var dirty: Bool {
        guard didLoad, !isViewer else { return false }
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
                    if isViewer {
                        Text("這個訂閱屬於唯讀共享清單，僅供檢視。")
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
                        managementActions(task)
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
        .interactiveDismissDisabled(dirty && !isViewer)
        .confirmationDialog("放棄尚未儲存的變更？", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("放棄變更", role: .destructive) { dismiss() }
            Button("繼續編輯", role: .cancel) {}
        }
        .confirmationDialog(
            "刪除訂閱「\(loadedTask?.title ?? trimmedTitle)」？它會移到垃圾桶。",
            isPresented: $confirmDelete,
            titleVisibility: .visible
        ) {
            Button("刪除訂閱", role: .destructive) {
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
                userChoseIcon = true
                icon = picked
            }
        }
        .task {
            await loadInitialState()
        }
        .onDisappear {
            suggestTask?.cancel()
        }
        .onChange(of: title) { _, next in
            guard didLoad, !isViewer else { return }
            scheduleAutoSuggest(for: next)
        }
    }

    private var headerBar: some View {
        HStack {
            PillButton(title: isViewer ? "關閉" : "取消") {
                if dirty && !isViewer {
                    confirmDiscard = true
                } else {
                    dismiss()
                }
            }
            .accessibilityIdentifier("subEditor.cancel")

            Spacer()

            Text(isCreatingNew ? "新增訂閱" : (isViewer ? "訂閱詳情" : "編輯訂閱"))
                .txt(17, .bold)
                .foregroundStyle(Palette.text)

            Spacer()

            if isViewer {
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
                    if !isViewer {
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
            .disabled(isViewer)
            .accessibilityLabel("選擇服務圖示")
            .accessibilityIdentifier("subEditor.iconButton")

            if !isViewer && !suggestions.isEmpty {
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
            } else if !isViewer && suggestionError {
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
                    .disabled(isViewer)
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
                    .disabled(isViewer)
                    .accessibilityIdentifier("subEditor.amountField")

                if isViewer {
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
                if isViewer {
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
                    guard !isViewer else { return }
                    withAnimation(Motion.toggle(reduceMotion)) {
                        showDatePicker.toggle()
                        pickerMonth = firstChargeDay.firstOfMonth
                    }
                } label: {
                    rowDisplay(
                        "首次扣款日",
                        value: "\(firstChargeDay.year)年\(firstChargeDay.month)月\(firstChargeDay.day)日",
                        showChevron: !isViewer
                    )
                }
                .buttonStyle(.plain)
                .disabled(isViewer)
                .accessibilityIdentifier("subEditor.firstChargeButton")

                if showDatePicker && !isViewer {
                    MonthPicker(month: $pickerMonth, selected: firstChargeDay, today: model.today) { picked in
                        firstChargeDay = picked
                        withAnimation(Motion.toggle(reduceMotion)) {
                            showDatePicker = false
                        }
                    }
                    .padding(.vertical, 8)
                }

                Rectangle().fill(Palette.separatorSoft).frame(height: 1)

                if isViewer {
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
                if isViewer {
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
                    .disabled(isViewer)
                    .padding(.vertical, 12)
                    .accessibilityIdentifier("subEditor.noteField")
            }
            .padding(.horizontal, 14)
            .card(16, color: Palette.raised)
        }
    }

    private func managementActions(_ task: TodoTask) -> some View {
        VStack(spacing: 8) {
            if isStopped {
                Button {
                    resumeSubscription(task)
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
                    stopSubscription(task)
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
                title = prefill.title
                amountText = prefill.amount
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
            amountText = sub.amount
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
        let q = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 2 else {
            suggestions = []
            suggestionError = false
            return
        }
        suggestTask = Task {
            if !immediate {
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
            }
            suggestionError = false
            do {
                let items = try await searchService.search(term: q)
                guard !Task.isCancelled else { return }
                suggestions = items
                // Auto-suggest the first result's icon without ever overwriting an icon the user chose.
                if !userChoseIcon, let first = items.first {
                    if let encoded = try? await searchService.fetchEncodedIcon(for: first),
                       !Task.isCancelled,
                       !userChoseIcon {
                        icon = .image(encoded)
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                suggestionError = true
            }
        }
    }

    private func pickSuggestedResult(_ item: AppStoreAppResult) {
        userChoseIcon = true
        Task {
            if let encoded = try? await searchService.fetchEncodedIcon(for: item) {
                icon = .image(encoded)
            }
        }
    }

    private func save() {
        guard !isViewer, !isSaving else { return }
        guard !trimmedTitle.isEmpty else {
            validationMessage = "請輸入服務名稱"
            return
        }
        guard let canonicalAmount = parsedAmount else {
            validationMessage = "請輸入有效金額"
            return
        }
        validationMessage = nil
        isSaving = true

        let targetTitle = trimmedTitle
        let targetSub = Subscription(amount: canonicalAmount, currency: currency, icon: icon)
        let targetRepeat = repeatRule
        let targetDay = firstChargeDay
        let targetReminders = currentReminders
        let targetProjectId = projectId ?? model.inbox?.id ?? model.editableProjects.first?.id
        let targetNote = note

        Task {
            defer { isSaving = false }
            if isCreatingNew {
                let input = CreateTaskInput(
                    projectId: targetProjectId,
                    title: targetTitle,
                    content: targetNote,
                    schedule: .allDay(targetDay),
                    reminders: targetReminders,
                    repeat: targetRepeat,
                    subscription: targetSub
                )
                if await model.createSubscription(input) != nil {
                    model.defaults.set(currency, forKey: Self.lastCurrencyKey)
                    dismiss()
                }
            } else if let editingId = loadedTask?.id {
                // Re-read the latest task before patching and only include fields that changed.
                guard let latest = try? await model.api.getTask(id: editingId) else {
                    dismiss()
                    return
                }
                var patch = UpdateTaskInput(taskId: editingId)
                var hasChange = false
                if targetTitle != latest.title {
                    patch.title = targetTitle
                    hasChange = true
                }
                if targetNote != latest.content {
                    patch.content = targetNote
                    hasChange = true
                }
                if let pid = targetProjectId, pid != latest.projectId {
                    patch.projectId = pid
                    hasChange = true
                }
                if latest.schedule?.startDay != targetDay || latest.schedule?.isAllDay != true || latest.schedule?.isMultiDay == true {
                    patch.schedule = .set(.allDay(targetDay))
                    hasChange = true
                }
                if targetRepeat != latest.repeat {
                    patch.repeat = .set(targetRepeat)
                    hasChange = true
                }
                if targetReminders != latest.reminders {
                    patch.reminders = targetReminders
                    hasChange = true
                }
                if latest.subscription != targetSub {
                    patch.subscription = .set(targetSub)
                    hasChange = true
                }
                if !hasChange {
                    dismiss()
                    return
                }
                let finalPatch = patch
                if await model.perform({ try await $0.updateTask(finalPatch) }) != nil {
                    model.defaults.set(currency, forKey: Self.lastCurrencyKey)
                    dismiss()
                }
            }
        }
    }

    private func stopSubscription(_ task: TodoTask) {
        guard let rrule = task.repeat,
              let stopped = SubscriptionSchedule.stoppedRRule(rrule, on: model.today) else {
            return
        }
        isSaving = true
        Task {
            defer { isSaving = false }
            var patch = UpdateTaskInput(taskId: task.id)
            patch.repeat = .set(stopped)
            let finalPatch = patch
            if await model.perform({ try await $0.updateTask(finalPatch) }) != nil {
                dismiss()
            }
        }
    }

    private func resumeSubscription(_ task: TodoTask) {
        guard let start = task.schedule?.startDay,
              let rrule = task.repeat,
              let decision = SubscriptionSchedule.resumeAction(start: start, rrule: rrule, today: model.today) else {
            return
        }
        switch decision {
        case .removeUntil(let resumedRRule):
            isSaving = true
            Task {
                defer { isSaving = false }
                var patch = UpdateTaskInput(taskId: task.id)
                patch.repeat = .set(resumedRRule)
                let finalPatch = patch
                if await model.perform({ try await $0.updateTask(finalPatch) }) != nil {
                    dismiss()
                }
            }
        case .createNew(let startDay, let resumedRRule):
            // Keep the stopped record untouched as history and switch the editor into a prefilled
            // new subscription starting today so skipped months are never counted.
            loadedTask = nil
            isCreatingNew = true
            showResumedHistoryBanner = true
            firstChargeDay = startDay
            pickerMonth = startDay.firstOfMonth
            repeatRule = resumedRRule
            captureBaseline()
        }
    }

    private func deleteCurrent() {
        guard let id = loadedTask?.id else { return }
        isSaving = true
        Task {
            defer { isSaving = false }
            if await model.deleteTask(id: id) {
                dismiss()
            }
        }
    }
}

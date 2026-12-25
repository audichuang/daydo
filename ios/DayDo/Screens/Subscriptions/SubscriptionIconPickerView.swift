import PhotosUI
import SwiftUI
import UIKit
import DayDoCore

/// Sheet for picking a subscription's icon via App Store search, Photo Library (`PhotosPicker`),
/// emoji input, or clearing back to the stable-color first letter.
struct SubscriptionIconPickerView: View {
    @Environment(\.accent) private var accent
    @Environment(\.dismiss) private var dismiss

    var initialQuery: String
    var currentIcon: SubscriptionIcon?
    var titleFallback: String
    var searchService: any AppStoreIconSearching
    var onSelect: (SubscriptionIcon?) -> Void

    @State private var query: String
    @State private var results: [AppStoreAppResult] = []
    @State private var isSearching = false
    @State private var searchFailed = false
    @State private var isEncoding = false
    @State private var encodeError: String?
    @State private var emojiInput = ""
    @State private var photoItem: PhotosPickerItem?
    @State private var searchTask: Task<Void, Never>?
    @State private var pickTask: Task<Void, Never>?
    @State private var previewImages: [Int: UIImage] = [:]

    private static let quickEmojis = ["🎵", "🎬", "☁️", "✨", "📝", "📰", "🎮", "🏋️", "📦", "🔒", "📱", "🎧"]

    init(
        initialQuery: String,
        currentIcon: SubscriptionIcon?,
        titleFallback: String,
        searchService: any AppStoreIconSearching,
        onSelect: @escaping (SubscriptionIcon?) -> Void
    ) {
        self.initialQuery = initialQuery
        self.currentIcon = currentIcon
        self.titleFallback = titleFallback
        self.searchService = searchService
        self.onSelect = onSelect
        _query = State(initialValue: initialQuery)
        if case let .emoji(e) = currentIcon {
            _emojiInput = State(initialValue: e)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                PillButton(title: "關閉") { dismiss() }
                Spacer()
                Text("選擇圖示").txt(17, .bold).foregroundStyle(Palette.text)
                Spacer()
                if currentIcon != nil {
                    PillButton(title: "清除") {
                        pickTask?.cancel()
                        onSelect(nil)
                        dismiss()
                    }
                } else {
                    Color.clear.frame(width: 64, height: 38)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 16)
            .frame(height: 68)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    appStoreSection
                    photoAndEmojiSection
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 32)
            }
        }
        .background(Palette.card)
        .adaptiveSheet(detents: [.large], macSize: CGSize(width: 440, height: 560))
        .onAppear {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                scheduleSearch(for: trimmed, immediate: true)
            }
        }
        .onDisappear {
            searchTask?.cancel()
            // A download still running must not replace what was chosen instead.
            pickTask?.cancel()
        }
        .onChange(of: query) { _, next in
            scheduleSearch(for: next, immediate: false)
        }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            loadPhoto(item)
        }
    }

    private var appStoreSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "App Store 服務圖示")

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15))
                    .foregroundStyle(Palette.textTertiary)
                TextField("搜尋服務名稱（例如 Spotify）", text: $query)
                    .txt(15)
                    .foregroundStyle(Palette.text)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit {
                        scheduleSearch(for: query, immediate: true)
                    }
                    .accessibilityIdentifier("subIconPicker.searchField")
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(Palette.textTertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除搜尋")
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.raised))

            if let encodeError {
                Text(encodeError)
                    .txt(13)
                    .foregroundStyle(Palette.danger)
            }

            if isSearching {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("搜尋中…").txt(13).foregroundStyle(Palette.textSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 20)
            } else if searchFailed {
                HStack(spacing: 10) {
                    Text("搜尋失敗，請檢查網路後重試")
                        .txt(13)
                        .foregroundStyle(Palette.textSecondary)
                    Spacer()
                    Button("重試") {
                        scheduleSearch(for: query, immediate: true)
                    }
                    .txt(13, .semibold)
                    .foregroundStyle(accent.text)
                    .buttonStyle(.press)
                    .accessibilityIdentifier("subIconPicker.retry")
                }
                .padding(14)
                .card(12, color: Palette.raised)
            } else if !results.isEmpty {
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4),
                    spacing: 12
                ) {
                    ForEach(results) { item in
                        Button {
                            pickAppStoreResult(item)
                        } label: {
                            VStack(spacing: 6) {
                                resultThumbnail(for: item)
                                Text(item.name)
                                    .txt(11, .medium)
                                    .foregroundStyle(Palette.textBody)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.press)
                        .hoverEffect(.highlight)
                        .disabled(isEncoding)
                        .accessibilityLabel("選取 \(item.name) 圖示")
                        .accessibilityIdentifier("subIconPicker.result.\(item.name)")
                    }
                }
                .padding(12)
                .card(16, color: Palette.raised)
            } else if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("找不到相符的 App，可改用相簿圖片或 Emoji")
                    .txt(13)
                    .foregroundStyle(Palette.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 16)
            }
        }
    }

    @ViewBuilder
    private func resultThumbnail(for item: AppStoreAppResult) -> some View {
        let size = SubscriptionMetrics.pickerIconSize
        let radius = (size * SubscriptionMetrics.iconCornerRatio).rounded()
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Group {
            if let img = previewImages[item.id] {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(shape)
            } else {
                ZStack {
                    shape.fill(Palette.control)
                    Image(systemName: "app")
                        .font(.system(size: 17))
                        .foregroundStyle(Palette.textTertiary)
                }
                .frame(width: size, height: size)
                .task(id: item.id) {
                    if let img = await searchService.fetchPreviewImage(for: item), !Task.isCancelled {
                        previewImages[item.id] = img
                    }
                }
            }
        }
        .shadow(color: Palette.subscriptionBadgeShadow, radius: 2, y: 1)
    }

    private var photoAndEmojiSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "自訂圖示")

            VStack(spacing: 0) {
                PhotosPicker(selection: $photoItem, matching: .images, photoLibrary: .shared()) {
                    SubscriptionPhotoPickerLabel(tint: accent.text)
                }
                .buttonStyle(.plain)
                .disabled(isEncoding)
                .accessibilityIdentifier("subIconPicker.photos")

                Rectangle().fill(Palette.separatorSoft).frame(height: 1)

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Image(systemName: "face.smiling")
                            .font(.system(size: 17))
                            .foregroundStyle(Palette.textSecondary)
                            .frame(width: 28)
                        TextField("輸入 Emoji", text: $emojiInput)
                            .txt(15)
                            .foregroundStyle(Palette.text)
                            .accessibilityIdentifier("subIconPicker.emojiField")
                        Button("套用") {
                            applyEmoji(emojiInput)
                        }
                        .txt(13, .semibold)
                        .foregroundStyle(accent.text)
                        .disabled(emojiInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .buttonStyle(.press)
                        .accessibilityIdentifier("subIconPicker.applyEmoji")
                    }
                    .frame(minHeight: 46)

                    FlowLayout(spacing: 8) {
                        ForEach(Self.quickEmojis, id: \.self) { emoji in
                            Button {
                                applyEmoji(emoji)
                            } label: {
                                Text(emoji)
                                    .txt(22)
                                    .frame(width: 40, height: 40)
                                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.control))
                            }
                            .buttonStyle(.press)
                            .hoverEffect(.highlight)
                            .accessibilityLabel("使用 \(emoji)")
                        }
                    }
                    .padding(.bottom, 12)
                }
            }
            .padding(.horizontal, 14)
            .card(16, color: Palette.raised)
        }
    }

    private func scheduleSearch(for raw: String, immediate: Bool) {
        searchTask?.cancel()
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            results = []
            isSearching = false
            searchFailed = false
            return
        }
        searchTask = Task {
            if !immediate {
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
            }
            isSearching = true
            searchFailed = false
            do {
                let items = try await searchService.search(term: trimmed)
                guard !Task.isCancelled else { return }
                results = items
                previewImages = [:]
                isSearching = false
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                isSearching = false
                searchFailed = true
            }
        }
    }

    private func pickAppStoreResult(_ result: AppStoreAppResult) {
        encodeError = nil
        isEncoding = true
        pickTask = Task {
            defer { isEncoding = false }
            do {
                let b64 = try await searchService.fetchEncodedIcon(for: result)
                guard !Task.isCancelled else { return }
                onSelect(.image(b64))
                dismiss()
            } catch {
                guard !Task.isCancelled else { return }
                encodeError = error.localizedDescription
            }
        }
    }

    private func loadPhoto(_ item: PhotosPickerItem) {
        encodeError = nil
        isEncoding = true
        pickTask = Task {
            defer {
                isEncoding = false
                photoItem = nil
            }
            guard let data = try? await item.loadTransferable(type: Data.self) else {
                encodeError = "無法讀取所選圖片"
                return
            }
            let encoded = await Task.detached(priority: .userInitiated) {
                SubscriptionIconCache.encodeSquareJPEG(from: data)
            }.value
            guard !Task.isCancelled else { return }
            guard let encoded else {
                encodeError = "圖片無法轉成圖示格式"
                return
            }
            onSelect(.image(encoded))
            dismiss()
        }
    }

    private func applyEmoji(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return }
        let single = String(first)
        guard single.utf8.count <= Subscription.maxEmojiUTF8Length else { return }
        pickTask?.cancel()
        onSelect(.emoji(single))
        dismiss()
    }
}

private struct SubscriptionPhotoPickerLabel: View {
    var tint: Color

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "photo.on.rectangle")
                .font(.system(size: 17))
                .foregroundStyle(tint)
                .frame(width: 28)
            Text("從相簿選擇圖片")
                .txt(15)
                .foregroundStyle(Palette.text)
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Palette.textTertiary)
        }
        .frame(minHeight: 50)
        .contentShape(Rectangle())
    }
}

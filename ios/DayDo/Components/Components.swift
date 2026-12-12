import SwiftUI
import UIKit
import DayDoCore

/// Tactile press feedback style for interactive controls.
struct PressButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.96
    var opacity: Double = 0.85
    var highlight: Color? = nil

    func makeBody(configuration: Configuration) -> some View {
        PressBody(configuration: configuration, scale: scale, opacity: opacity, highlight: highlight)
    }

    private struct PressBody: View {
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        let configuration: Configuration
        var scale: CGFloat
        var opacity: Double
        var highlight: Color?

        var body: some View {
            let pressed = configuration.isPressed
            configuration.label
                .background {
                    if let highlight {
                        highlight.opacity(pressed ? 1 : 0)
                    }
                }
                .scaleEffect(pressed && !reduceMotion ? scale : 1)
                .opacity(pressed ? opacity : 1)
                .animation(Motion.press(reduceMotion), value: pressed)
        }
    }
}

extension ButtonStyle where Self == PressButtonStyle {
    static var press: PressButtonStyle { PressButtonStyle() }
    static func press(scale: CGFloat = 0.96, opacity: Double = 0.85, highlight: Color? = nil) -> PressButtonStyle {
        PressButtonStyle(scale: scale, opacity: opacity, highlight: highlight)
    }
}

/// Round glass button used in the top toolbar (44×44 hit area).
struct GlassIconButton: View {
    var systemName: String
    var label: String
    var tint: Color = Palette.text
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.press)
        .glassEffect(.regular.interactive(), in: .circle)
        .hoverEffect(.highlight)
        .accessibilityLabel(label)
    }
}

/// Bottom-right floating action button used to open the task composer.
struct ComposeFAB: View {
    // The plus glyph is sized to the 56/60pt circle, not to the type scale.
    static let regularGlyphSize: CGFloat = 22
    static let compactGlyphSize: CGFloat = 24
    @Environment(\.accent) private var accent
    @Environment(\.isRegularWindow) private var isRegular
    @State private var tapHaptic = 0
    var action: () -> Void

    var body: some View {
        Button {
            tapHaptic += 1
            action()
        } label: {
            Image(systemName: "plus")
                .font(.system(size: isRegular ? Self.regularGlyphSize : Self.compactGlyphSize, weight: .semibold))
                .foregroundStyle(Palette.fabForeground)
                .frame(width: isRegular ? 56 : 60, height: isRegular ? 56 : 60)
                .background(Circle().fill(accent.color))
                .shadow(color: Palette.fabShadow, radius: 10, y: 6)
        }
        .buttonStyle(.press(scale: 0.94, opacity: 0.9))
        .hoverEffect(.lift)
        .padding(.trailing, isRegular ? 22 : 18)
        .padding(.bottom, isRegular ? 22 : 92)
        .accessibilityLabel("新增任務")
        .sensoryFeedback(.impact(weight: .light), trigger: tapHaptic)
    }
}

/// The 20pt square checkbox with priority-colored outline (1b).
struct TaskCheckbox: View {
    @Environment(\.accent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var done: Bool
    var priority: Priority
    var size: CGFloat = 20
    // Checkmark scales with the box so 16pt Mac and 20pt phone boxes match.
    static let checkmarkRatio: CGFloat = 0.55
    var body: some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .strokeBorder(done ? accent.color : Palette.priority(priority), lineWidth: 2)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(done ? accent.color : .clear))
            .overlay {
                if done {
                    Image(systemName: "checkmark")
                        .font(.system(size: size * Self.checkmarkRatio, weight: .heavy))
                        .foregroundStyle(Self.checkmarkColor(accent: accent))
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.4).combined(with: .opacity))
                }
            }
            .frame(width: size, height: size)
            .animation(Motion.checkbox(reduceMotion), value: done)
    }

    static func checkmarkColor(accent: AccentTheme) -> Color {
        Palette.onLightFill
    }
}

struct ListDot: View {
    var color: String?
    var size: CGFloat = 7
    // Corner follows dot size so every ListDot keeps the same squircle shape.
    static let cornerRatio: CGFloat = 0.3
    var body: some View {
        RoundedRectangle(cornerRadius: size * Self.cornerRatio).fill(Palette.listColor(color)).frame(width: size, height: size)
    }
}

final class AvatarImageCache: @unchecked Sendable {
    static let shared = AvatarImageCache()

    private let memory = NSCache<NSString, UIImage>()
    private let session: URLSession

    private init() {
        memory.countLimit = 128
        let urlCache = URLCache(memoryCapacity: 16 * 1024 * 1024, diskCapacity: 64 * 1024 * 1024)
        let config = URLSessionConfiguration.default
        config.urlCache = urlCache
        config.requestCachePolicy = .returnCacheDataElseLoad
        session = URLSession(configuration: config)
    }

    func cachedImage(for urlString: String) -> UIImage? {
        memory.object(forKey: urlString as NSString)
    }

    func loadImage(from urlString: String) async -> UIImage? {
        if let cached = memory.object(forKey: urlString as NSString) {
            return cached
        }
        guard let url = URL(string: urlString) else { return nil }
        if url.isFileURL {
            guard let data = try? Data(contentsOf: url), let image = UIImage(data: data) else {
                return nil
            }
            memory.setObject(image, forKey: urlString as NSString)
            return image
        }
        guard url.scheme?.lowercased() == "https" else { return nil }
        var request = URLRequest(url: url)
        request.cachePolicy = .returnCacheDataElseLoad
        guard let (data, response) = try? await session.data(for: request) else {
            return nil
        }
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            return nil
        }
        guard let image = UIImage(data: data) else { return nil }
        memory.setObject(image, forKey: urlString as NSString)
        return image
    }
}

struct AvatarView: View {
    // Initials scale with the fixed circle, not with textScale, so they never overflow it.
    static let initialRatio: CGFloat = 0.42
    static let minInitialSize: CGFloat = 9
    @Environment(\.accent) private var accent

    var member: Member?
    var size: CGFloat = 32
    var fallbackColor: String? = nil

    @State private var loadedUrl: String?
    @State private var loadedImage: UIImage?

    private var urlString: String? {
        guard let raw = member?.avatarUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        return raw
    }

    private var resolvedImage: UIImage? {
        guard let urlString else { return nil }
        if loadedUrl == urlString, let loadedImage {
            return loadedImage
        }
        return AvatarImageCache.shared.cachedImage(for: urlString)
    }

    private var fillColor: Color {
        Palette.avatarColor(member?.color, fallback: fallbackColor ?? accent.hex)
    }

    var body: some View {
        Group {
            if let image = resolvedImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(Circle())
                    .accessibilityLabel(member?.name ?? "頭像")
            } else {
                Text(member?.initial ?? "")
                    .font(.system(size: max(Self.minInitialSize, (size * Self.initialRatio).rounded()), weight: .bold))
                    .foregroundStyle(Palette.onLightFill)
                    .frame(width: size, height: size)
                    .background(Circle().fill(fillColor))
            }
        }
        .frame(width: size, height: size)
        .task(id: urlString) {
            guard let urlString else {
                loadedUrl = nil
                loadedImage = nil
                return
            }
            if let cached = AvatarImageCache.shared.cachedImage(for: urlString) {
                loadedUrl = urlString
                loadedImage = cached
                return
            }
            let image = await AvatarImageCache.shared.loadImage(from: urlString)
            if !Task.isCancelled {
                loadedUrl = urlString
                loadedImage = image
            }
        }
    }
}

struct TagChip: View {
    var name: String
    var label: String
    var color: String?
    var neutral: Bool = false
    var body: some View {
        let (bg, fg) = Palette.tagStyle(name, color: color, neutral: neutral)
        Text("# " + label)
            .txt(12, .medium)
            .foregroundStyle(fg)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(bg))
    }
}

/// Pill used for options (reminders, repeat, durations).
/// Group label above a settings/form card (see ios/DESIGN.md 設定與表單).
struct SectionHeader: View {
    var title: String
    var body: some View {
        Text(title).txt(12, .semibold).foregroundStyle(Palette.textTertiary).padding(.leading, 4)
    }
}

struct OptionChip: View {
    @Environment(\.accent) private var accent
    var label: String
    var on: Bool
    var filled = false
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(label)
                .txt(13, .semibold)
                .foregroundStyle(on ? (filled ? accent.onAccent : accent.text) : Palette.textNav)
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(Capsule().fill(on ? (filled ? accent.color : accent.soft) : (filled ? Palette.chip : .clear)))
                .overlay(Capsule().strokeBorder(on ? accent.color : (filled ? .clear : Palette.border), lineWidth: 1))
        }
        .buttonStyle(.press)
        .hoverEffect(.highlight)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Selectable capsule chip used by member filters (日曆 / 全部).
struct FilterChip: View {
    var label: String
    var on: Bool
    var identifier: String? = nil
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .txt(13, .semibold)
                .foregroundStyle(on ? Palette.background : Palette.textNav)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(Capsule().fill(on ? Palette.text : .clear))
                .overlay(Capsule().strokeBorder(on ? Palette.text : Palette.separator))
        }
        .buttonStyle(.press)
        .hoverEffect(.highlight)
        .accessibilityAddTraits(on ? .isSelected : [])
        .modifier(OptionalAccessibilityIdentifier(identifier: identifier))
    }
}

private struct OptionalAccessibilityIdentifier: ViewModifier {
    var identifier: String?
    func body(content: Content) -> some View {
        if let identifier {
            content.accessibilityIdentifier(identifier)
        } else {
            content
        }
    }
}

/// Row of member filter chips: (全部) (我的) (<partner>的).
struct MemberFilterChips: View {
    var members: [Member]
    @Binding var selection: String?

    private var orderedMembers: [Member] {
        members.filter(\.isMe) + members.filter { !$0.isMe }
    }

    var body: some View {
        HStack(spacing: 6) {
            FilterChip(label: "全部", on: selection == nil, identifier: "memberFilter.all") {
                selection = nil
            }
            ForEach(orderedMembers) { m in
                FilterChip(
                    label: m.isMe ? "我的" : "\(m.name)的",
                    on: selection == m.id,
                    identifier: m.isMe ? "memberFilter.me" : "memberFilter.\(m.id)"
                ) {
                    selection = m.id
                }
            }
        }
    }
}

/// Primary/secondary pill buttons in sheet headers (取消 / 儲存 / 確定).
struct PillButton: View {
    @Environment(\.accent) private var accent
    enum Kind { case primary, secondary, disabled }
    var title: String
    var kind: Kind = .secondary
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title)
                .txt(14, kind == .secondary ? .semibold : .bold)
                .foregroundStyle(kind == .primary ? accent.onAccent : (kind == .disabled ? Palette.textDisabled : Palette.textDay))
                .padding(.horizontal, 16)
                .frame(height: 38)
                .background(Capsule().fill(kind == .primary ? accent.color : (kind == .disabled ? Palette.separator : Palette.control)))
        }
        .buttonStyle(.press)
        .hoverEffect(.highlight)
        .disabled(kind == .disabled)
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, maxX: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > width { x = 0; y += rowH + spacing; rowH = 0 }
            x += sz.width + spacing
            maxX = max(maxX, x - spacing)
            rowH = max(rowH, sz.height)
        }
        return CGSize(width: proposal.width ?? maxX, height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + sz.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
        }
    }
}

/// Small date calendar used by the date panel (4b).
struct MonthPicker: View {
    @Environment(\.accent) private var accent
    @Binding var month: LocalDay
    var selected: LocalDay?
    var today: LocalDay
    var pick: (LocalDay) -> Void
    @State private var pickHaptic = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { month = month.adding(months: -1) } label: { Image(systemName: "chevron.left").frame(width: 36, height: 32) }
                Spacer()
                Text(month.year == today.year ? "\(month.month)月" : "\(String(month.year)) 年 \(month.month) 月").txt(17, .bold).foregroundStyle(Palette.text)
                Spacer()
                Button { month = month.adding(months: 1) } label: { Image(systemName: "chevron.right").frame(width: 36, height: 32) }
            }
            .foregroundStyle(Palette.textSecondary)
            .buttonStyle(.press)
            HStack(spacing: 0) {
                ForEach(LocalDay.weekdaySymbols, id: \.self) { w in
                    Text(w).txt(11).foregroundStyle(Palette.textTertiary).frame(maxWidth: .infinity)
                }
            }
            .padding(.bottom, 2)
            let days = MonthLayout.gridDays(for: month)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 0) {
                ForEach(days, id: \.self) { d in
                    let sel = d == selected, isToday = d == today, inMonth = d.month == month.month
                    Button {
                        pickHaptic += 1
                        pick(d)
                    } label: {
                        Text("\(d.day)")
                            .txt(14, sel || isToday ? .bold : .medium)
                            .foregroundStyle(sel ? accent.onAccent : (isToday ? Palette.todayText(accent: accent) : Palette.textDay))
                            .frame(width: 38, height: 38)
                            .background(Circle().fill(sel ? accent.color : (isToday ? Palette.todayFill(accent: accent) : .clear)))
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.press(scale: 0.92, opacity: 0.85))
                    .opacity(inMonth ? 1 : 0.38)
                    .accessibilityLabel(DateText.full(d))
                    .accessibilityIdentifier("monthDay.\(d)")
                    .accessibilityAddTraits(sel ? .isSelected : [])
                }
            }
        }
        .sensoryFeedback(.selection, trigger: pickHaptic)
    }
}

extension Int64 {
    var byteText: String { ByteCountFormatter.string(fromByteCount: self, countStyle: .file) }
}

private struct IsRegularWindowKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var isRegularWindow: Bool {
        get { self[IsRegularWindowKey.self] }
        set { self[IsRegularWindowKey.self] = newValue }
    }
}

private struct AdaptiveSheetModifier: ViewModifier {
    @Environment(\.isRegularWindow) private var isRegularWindow
    var detents: Set<PresentationDetent>
    var selection: Binding<PresentationDetent>?
    var dragIndicator: Visibility
    var macSize: CGSize?

    func body(content: Content) -> some View {
        if Platform.isMac {
            let size = macSize ?? CGSize(width: 460, height: 520)
            content
                .frame(width: size.width, height: size.height)
                .presentationSizing(.fitted)
                .presentationBackground(Palette.card)
                .menuIndicator(.hidden)
        } else if isRegularWindow {
            content
                .presentationSizing(.form)
                .presentationBackground(Palette.card)
        } else if let selection {
            content
                .presentationDetents(detents, selection: selection)
                .presentationDragIndicator(dragIndicator)
                .presentationBackground(Palette.card)
                .presentationCornerRadius(28)
        } else {
            content
                .presentationDetents(detents)
                .presentationDragIndicator(dragIndicator)
                .presentationBackground(Palette.card)
                .presentationCornerRadius(28)
        }
    }
}

extension View {
    func adaptiveSheet(
        detents: Set<PresentationDetent>,
        selection: Binding<PresentationDetent>? = nil,
        dragIndicator: Visibility = .automatic,
        macSize: CGSize? = nil
    ) -> some View {
        modifier(AdaptiveSheetModifier(detents: detents, selection: selection, dragIndicator: dragIndicator, macSize: macSize))
    }

    @ViewBuilder
    func plainMenuOnMac() -> some View {
        if Platform.isMac {
            self.buttonStyle(.plain)
        } else {
            self
        }
    }
}

/// Presents `UIActivityViewController` anchored to the host view on iPad so
/// share actions triggered from menus always have a valid popover source.
struct ActivityAnchor: UIViewRepresentable {
    @Binding var text: String?

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        guard let text, !context.coordinator.isPresenting else { return }
        context.coordinator.isPresenting = true
        DispatchQueue.main.async {
            guard let host = uiView.nearestViewController, host.presentedViewController == nil else {
                self.text = nil
                context.coordinator.isPresenting = false
                return
            }
            let activity = UIActivityViewController(activityItems: [text], applicationActivities: nil)
            if let popover = activity.popoverPresentationController {
                popover.sourceView = uiView
                popover.sourceRect = uiView.bounds
            }
            activity.completionWithItemsHandler = { _, _, _, _ in
                self.text = nil
                context.coordinator.isPresenting = false
            }
            host.present(activity, animated: true)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { var isPresenting = false }
}

extension UIView {
    var nearestViewController: UIViewController? {
        var responder: UIResponder? = self
        while let current = responder {
            if let vc = current as? UIViewController { return vc }
            responder = current.next
        }
        return nil
    }

    var enclosingScrollView: UIScrollView? {
        var current = superview
        while let view = current {
            if let scrollView = view as? UIScrollView { return scrollView }
            current = view.superview
        }
        return nil
    }
}

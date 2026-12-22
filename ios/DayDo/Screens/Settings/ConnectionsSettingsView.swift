import SwiftUI
import DayDoCore

struct ConnectionsSettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accent) private var accent
    @Environment(\.isRegularWindow) private var isRegular
    @State private var loadFailed = false
    @State private var revokingId: String?
    @State private var confirmRevoke: AccountConnection?
    @State private var revokeError: String?

    private var deviceConnections: [AccountConnection] {
        let devices = model.connections.filter { $0.kind == .device }
        return devices.filter(\.isCurrentDevice) + devices.filter { !$0.isCurrentDevice }
    }

    private var mcpConnections: [AccountConnection] {
        model.connections.filter { $0.kind == .mcp }
    }

    var body: some View {
        ZStack {
            Palette.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !model.connectionsLoaded && loadFailed {
                        HStack(spacing: 12) {
                            Text("無法載入連線裝置")
                                .txt(14)
                                .foregroundStyle(Palette.textSecondary)
                            Spacer()
                            Button("重試") {
                                Task { await fetchConnections() }
                            }
                            .txt(14, .semibold)
                            .foregroundStyle(accent.text)
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("connections.retry")
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 52)
                        .card()
                    } else if !model.connectionsLoaded {
                        HStack(spacing: 12) {
                            ProgressView().tint(Palette.textSecondary)
                            Text("正在載入連線裝置…")
                                .txt(14)
                                .foregroundStyle(Palette.textSecondary)
                            Spacer()
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 52)
                        .card()
                    } else {
                        if let revokeError {
                            Text(revokeError)
                                .txt(13)
                                .foregroundStyle(Palette.danger)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .card(12, color: Palette.raised)
                                .accessibilityIdentifier("connections.error")
                        }

                        if !deviceConnections.isEmpty {
                            connectionGroup(title: "裝置", items: deviceConnections)
                        }

                        if !mcpConnections.isEmpty {
                            connectionGroup(title: "AI 工具", items: mcpConnections)
                        }

                        if deviceConnections.isEmpty && mcpConnections.isEmpty {
                            Text("沒有已連線的裝置或工具")
                                .txt(14)
                                .foregroundStyle(Palette.textSecondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 40)
                                .card()
                        }

                        if loadFailed {
                            HStack(spacing: 12) {
                                Text("更新失敗")
                                    .txt(13)
                                    .foregroundStyle(Palette.textSecondary)
                                Spacer()
                                Button("重試") {
                                    Task { await fetchConnections() }
                                }
                                .txt(13, .semibold)
                                .foregroundStyle(accent.text)
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("connections.retry")
                            }
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                            .card()
                        }
                    }
                }
                .frame(maxWidth: isRegular ? 680 : .infinity)
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, isRegular ? 32 : 140)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
        }
        .navigationTitle(SettingsRoute.connections.title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: model.isSignedIn) {
            await fetchConnections()
        }
        .alert(
            alertTitle(for: confirmRevoke),
            isPresented: Binding(
                get: { confirmRevoke != nil },
                set: { if !$0 { confirmRevoke = nil } }
            ),
            presenting: confirmRevoke
        ) { connection in
            Button("取消", role: .cancel) {}
            Button(actionTitle(for: connection), role: .destructive) {
                performRevoke(connection)
            }
        } message: { connection in
            Text(alertMessage(for: connection))
        }
    }

    private func connectionGroup(title: String, items: [AccountConnection]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader(title: title)
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, connection in
                    if index > 0 {
                        Rectangle().fill(Palette.separatorSoft).frame(height: 1).padding(.leading, 50)
                    }
                    connectionRow(connection)
                }
            }
            .card()
        }
    }

    private func connectionRow(_ connection: AccountConnection) -> some View {
        HStack(spacing: 12) {
            Image(systemName: iconName(for: connection))
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(accent.text)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(displayName(for: connection))
                    .txt(15)
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                Text("上次使用：\(lastUsedText(connection.lastUsedAt))")
                    .txt(12)
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(1)
            }
            Spacer()
            if connection.isCurrentDevice {
                Text("這台裝置")
                    .txt(13)
                    .foregroundStyle(Palette.textSecondary)
            } else if revokingId == connection.id {
                ProgressView()
                    .tint(Palette.textSecondary)
            } else {
                Button(actionTitle(for: connection)) {
                    confirmRevoke = connection
                }
                .txt(14, .semibold)
                .foregroundStyle(Palette.danger)
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .frame(minHeight: Platform.isMac ? 28 : 44)
                .contentShape(Rectangle())
                .disabled(revokingId != nil)
                .accessibilityIdentifier("connections.revoke.\(connection.id)")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(minHeight: 56)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("connections.row.\(connection.id)")
    }

    private func iconName(for connection: AccountConnection) -> String {
        switch connection.kind {
        case .device:
            let lower = (connection.name ?? "").lowercased()
            if lower.contains("mac") { return "laptopcomputer" }
            if lower.contains("ipad") { return "ipad" }
            if lower.contains("iphone") { return "iphone" }
            return "laptopcomputer.and.iphone"
        case .mcp:
            return "sparkles"
        }
    }

    private func displayName(for connection: AccountConnection) -> String {
        if let name = connection.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        switch connection.kind {
        case .device: return "未命名裝置"
        case .mcp: return "未命名工具"
        }
    }

    private func actionTitle(for connection: AccountConnection) -> String {
        switch connection.kind {
        case .device: "登出"
        case .mcp: "中斷"
        }
    }

    private func alertTitle(for connection: AccountConnection?) -> String {
        guard let connection else { return "" }
        let name = displayName(for: connection)
        switch connection.kind {
        case .device: return "登出「\(name)」？"
        case .mcp: return "中斷「\(name)」？"
        }
    }

    private func alertMessage(for connection: AccountConnection) -> String {
        let name = displayName(for: connection)
        switch connection.kind {
        case .device:
            return "「\(name)」將會被登出，下次使用需要重新登入。"
        case .mcp:
            return "「\(name)」將無法繼續存取你的資料，下次使用需要重新授權。"
        }
    }

    private func lastUsedText(_ ms: EpochMillis) -> String {
        let date = Date(epochMillis: ms)
        let day = LocalDay(date: date, in: .current)
        let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
        let hm = DateText.hm((comps.hour ?? 0) * 60 + (comps.minute ?? 0))
        let dayText = day.year == model.today.year
            ? DateText.relative(day, today: model.today)
            : "\(day.year) 年 \(DateText.monthDay(day))"
        return "\(dayText) \(hm)"
    }

    private func fetchConnections() async {
        guard model.syncEnabled, model.isSignedIn else { return }
        loadFailed = false
        do {
            _ = try await model.loadConnections()
        } catch is CancellationError {
            return
        } catch SyncError.signedOut {
            return
        } catch {
            if !Task.isCancelled {
                loadFailed = true
            }
        }
    }

    private func performRevoke(_ connection: AccountConnection) {
        guard revokingId == nil else { return }
        revokeError = nil
        revokingId = connection.id
        Task {
            defer { revokingId = nil }
            do {
                try await model.revokeConnection(id: connection.id)
            } catch is CancellationError {
                return
            } catch SyncError.signedOut {
                return
            } catch {
                revokeError = connection.kind == .device
                    ? "無法登出裝置，請再試一次"
                    : "無法中斷連線，請再試一次"
            }
        }
    }
}

import SwiftUI
import PulseCore

struct QuotaView: View {
    @ObservedObject var quota: QuotaStore
    // Shown below the quota cards once the conversation section is wired; nil hides it.
    var conversation: ConversationStore?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let now = context.date
            VStack(spacing: 0) {
                statusBar
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                    .padding(.bottom, 8)

                if quota.sources.isEmpty && !conversationHasContent {
                    emptyState
                        .padding(.horizontal, 18)
                        .padding(.bottom, 14)
                } else {
                    ScrollView {
                        VStack(spacing: 10) {
                            ForEach(orderedSources) { source in
                                sourceView(source, now: now)
                            }
                            if let conversation {
                                ConversationSection(store: conversation)
                                    .padding(.top, 6)
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, 2)
                        .padding(.bottom, 14)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    // MARK: - Ordering & Summaries

    /// The conversation section is worth showing on its own unless it can only say nothing was found.
    private var conversationHasContent: Bool {
        guard let conversation else { return false }
        if case .unavailable = conversation.report.state { return false }
        return true
    }

    private var orderedSources: [QuotaSource] {
        var configured: [QuotaSource] = []
        var unconfigured: [QuotaSource] = []
        for source in quota.sources {
            if case .unconfigured = source.state {
                unconfigured.append(source)
            } else {
                configured.append(source)
            }
        }
        return configured + unconfigured
    }

    private var freshestUpdate: Date? {
        quota.sources.compactMap(\.updatedAt).max()
    }

    private struct StatusSummary {
        let icon: String
        let tint: Color
        let text: String
    }

    private var problemSummary: StatusSummary? {
        var failed = 0
        var unauthorized = 0
        var offline = 0
        for source in quota.sources {
            switch source.state {
            case .failed: failed += 1
            case .unauthorized: unauthorized += 1
            case .offline: offline += 1
            default: break
            }
        }
        var parts: [String] = []
        if failed > 0 { parts.append("\(failed) 个来源读取失败") }
        if unauthorized > 0 { parts.append("\(unauthorized) 个来源登录已过期") }
        if offline > 0 { parts.append("\(offline) 个来源离线") }
        guard !parts.isEmpty else { return nil }
        let isOnlyOffline = failed == 0 && unauthorized == 0
        let icon = isOnlyOffline ? "wifi.slash" : (failed > 0 ? "exclamationmark.circle.fill" : "exclamationmark.triangle.fill")
        let tint: Color = failed > 0 ? .red : .orange
        return StatusSummary(icon: icon, tint: tint, text: parts.joined(separator: " · "))
    }

    // MARK: - Top Status Line

    private var statusBar: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(quota.refreshNote)
                    if let updated = freshestUpdate {
                        Text("·")
                        Text("更新于 \(QuotaFormat.clock(updated))")
                            .monospacedDigit()
                    }
                }
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)

                if let summary = problemSummary {
                    HStack(spacing: 4) {
                        Image(systemName: summary.icon)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(summary.tint)
                        Text(summary.text)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
            }
            Spacer(minLength: 4)
            Button {
                quota.refresh()
                conversation?.refresh()
            } label: {
                Group {
                    if let conversation {
                        ReadingRefreshIcon(quotaRefreshing: quota.refreshing, conversation: conversation)
                    } else {
                        SpinningRefreshIcon(spinning: quota.refreshing)
                    }
                }
                .frame(width: 24, height: 24)
                .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.primary.opacity(0.06)))
            }
            .buttonStyle(.plain)
            .disabled(quota.refreshing)
            .help(quota.refreshing ? "正在刷新…" : "立即刷新")
            .accessibilityLabel("刷新模型额度")
            .accessibilityIdentifier("quota.refresh")
        }
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "gauge.medium")
                .font(.system(size: 26, weight: .regular))
                .foregroundStyle(.secondary)
            Text("未检测到可读取额度的工具")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.primary)
            Text(verbatim: "可读取 Codex（~/.codex）、Antigravity（agy 命令或 Antigravity.app）和 cc-switch（~/.cc-switch）的额度；对话消耗另支持 Claude Code 与 dsh。安装后重新打开面板即可识别。")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Source Rendering

    @ViewBuilder
    private func sourceView(_ source: QuotaSource, now: Date) -> some View {
        switch source.state {
        case .unconfigured(let hint):
            unconfiguredRow(source, hint: hint)
                .accessibilityIdentifier("quota.source.\(source.id)")
        case .loading:
            sourceCard(source) {
                Text("刷新中…")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            } body: {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.75)
                        .frame(width: 12, height: 12)
                    Text("正在读取…")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
            }
            .accessibilityIdentifier("quota.source.\(source.id)")
        case .idle:
            sourceCard(source) {
                Text("尚未读取")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            } body: {
                Text("等待首次刷新")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 2)
            }
            .accessibilityIdentifier("quota.source.\(source.id)")
        case .unauthorized(let hint):
            sourceCard(source) {
                statusHeaderTag(icon: "exclamationmark.triangle.fill", tint: .orange, text: "登录已过期")
            } body: {
                problemRow(icon: "person.crop.circle.badge.exclamationmark", tint: .orange, message: hint)
            }
            .accessibilityIdentifier("quota.source.\(source.id)")
        case .offline:
            sourceCard(source) {
                statusHeaderTag(icon: "wifi.slash", tint: .orange, text: "离线")
            } body: {
                if hasCachedFigures(source), let updatedAt = source.updatedAt {
                    staleStatusBanner(icon: "wifi.slash", tint: .orange, title: "网络不可用", detail: nil, updatedAt: updatedAt)
                    dataBody(source, now: now)
                        .opacity(0.55)
                } else {
                    problemRow(icon: "wifi.slash", tint: .orange, message: "网络不可用")
                }
            }
            .accessibilityIdentifier("quota.source.\(source.id)")
        case .failed(let message):
            sourceCard(source) {
                statusHeaderTag(icon: "exclamationmark.circle.fill", tint: .red, text: "读取失败")
            } body: {
                if hasCachedFigures(source), let updatedAt = source.updatedAt {
                    staleStatusBanner(icon: "exclamationmark.circle.fill", tint: .red, title: "读取失败", detail: message, updatedAt: updatedAt)
                    dataBody(source, now: now)
                        .opacity(0.55)
                } else {
                    problemRow(icon: "exclamationmark.circle.fill", tint: .red, message: message)
                }
            }
            .accessibilityIdentifier("quota.source.\(source.id)")
        case .refreshing:
            sourceCard(source) {
                Text("刷新中…")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            } body: {
                dataBody(source, now: now)
            }
            .accessibilityIdentifier("quota.source.\(source.id)")
        case .ready:
            sourceCard(source) {
                readyHeaderStatus(source, now: now)
            } body: {
                dataBody(source, now: now)
            }
            .accessibilityIdentifier("quota.source.\(source.id)")
        }
    }

    private func unconfiguredRow(_ source: QuotaSource, hint: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .center, spacing: 6) {
                Text(source.name)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let badge = source.badge {
                    badgePill(badge)
                }
                Spacer(minLength: 4)
                Text("未检测到")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            Text(hint)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.02), in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(.primary.opacity(0.045)))
        .accessibilityElement(children: .combine)
    }

    private func sourceCard<Status: View, Body: View>(
        _ source: QuotaSource,
        @ViewBuilder status: () -> Status,
        @ViewBuilder body: () -> Body
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 6) {
                Text(source.name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let badge = source.badge {
                    badgePill(badge)
                }
                Spacer(minLength: 4)
                status()
            }
            body()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.032), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.065)))
    }

    private func badgePill(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(.primary.opacity(0.06), in: Capsule())
    }

    private func statusHeaderTag(icon: String, tint: Color, text: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 9))
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func readyHeaderStatus(_ source: QuotaSource, now: Date) -> some View {
        if source.isStale(now: now) {
            statusHeaderTag(icon: "exclamationmark.triangle.fill", tint: .orange, text: "数据可能已过期")
                .help(source.updatedAt.map { "上次更新于 \(QuotaFormat.clock($0))" } ?? "数据可能已过期")
        } else if let updatedAt = source.updatedAt {
            Text(QuotaFormat.clock(updatedAt))
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    // MARK: - Source Body Dispatch

    private func hasCachedFigures(_ source: QuotaSource) -> Bool {
        source.updatedAt != nil && (source.kind == .usage ? !source.usage.isEmpty : !source.groups.isEmpty)
    }

    @ViewBuilder
    private func dataBody(_ source: QuotaSource, now: Date) -> some View {
        if source.kind != .usage && source.groups.allSatisfy(\.gauges.isEmpty) {
            Text("没有可显示的额度数据")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .padding(.vertical, 2)
        } else {
            switch source.kind {
            case .subscription:
                subscriptionBody(source, now: now)
            case .balance:
                balanceBody(source)
            case .usage:
                usageBody(source)
            }
        }

        if !source.notices.isEmpty {
            VStack(spacing: 5) {
                ForEach(source.notices) { notice in
                    noticeRow(notice)
                }
            }
        }

        if !source.footnotes.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(source.footnotes.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: - Subscription

    private func subscriptionBody(_ source: QuotaSource, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(source.groups.enumerated()), id: \.element.id) { index, group in
                if index > 0 {
                    Rectangle()
                        .fill(.primary.opacity(0.06))
                        .frame(height: 0.5)
                        .padding(.vertical, 1)
                }
                VStack(alignment: .leading, spacing: 6) {
                    if !group.models.isEmpty {
                        Text(QuotaFormat.models(group.models))
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(group.models.joined(separator: " · "))
                    }
                    ForEach(group.gauges) { gauge in
                        meterRow(gauge, sourceName: source.name, now: now)
                    }
                }
            }
        }
    }

    private func meterRow(_ gauge: QuotaGauge, sourceName: String, now: Date) -> some View {
        let level = gauge.level
        let statusLabel = gauge.statusLabel
        let resetText = QuotaFormat.reset(gauge.resetsAt, now: now)
        let remainingText = QuotaFormat.remaining(gauge.remaining, limitReached: gauge.limitReached)

        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .center, spacing: 8) {
                Text(gauge.label)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: 38, alignment: .leading)
                    .lineLimit(1)

                QuotaMeterBar(remaining: gauge.remaining, limitReached: gauge.limitReached, level: level)

                Text(remainingText)
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                    .monospacedDigit()
                    .frame(width: 36, alignment: .trailing)
                    .lineLimit(1)
            }

            if statusLabel != nil || resetText != nil {
                HStack(spacing: 6) {
                    if let statusLabel {
                        let isWarning = level == .warning
                        HStack(spacing: 3) {
                            Image(systemName: isWarning ? "exclamationmark.triangle.fill" : "exclamationmark.circle.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(isWarning ? Color.orange : Color.red)
                            Text(statusLabel)
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(isWarning ? .secondary : .primary)
                        }
                    }
                    Spacer(minLength: 4)
                    if let resetText {
                        Text(resetText)
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.leading, 46)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(meterAccessibilityLabel(sourceName: sourceName, gauge: gauge, now: now))
        .accessibilityIdentifier("quota.gauge.\(gauge.id)")
    }

    private func meterAccessibilityLabel(sourceName: String, gauge: QuotaGauge, now: Date) -> String {
        let remaining = QuotaFormat.remaining(gauge.remaining, limitReached: gauge.limitReached)
        var parts = ["\(sourceName) \(gauge.label) 剩余 \(remaining)"]
        if let statusLabel = gauge.statusLabel {
            parts.append(statusLabel)
        }
        if let reset = QuotaFormat.reset(gauge.resetsAt, now: now) {
            parts.append(reset)
        }
        return parts.joined(separator: "，")
    }

    // MARK: - Balance

    private func balanceBody(_ source: QuotaSource) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(source.groups) { group in
                let label = group.models.isEmpty ? (group.gauges.first?.label ?? "") : QuotaFormat.models(group.models)
                ForEach(group.gauges) { gauge in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(label)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(group.models.joined(separator: " · "))
                        Spacer(minLength: 4)
                        Text(QuotaFormat.balance(gauge))
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .foregroundStyle(.primary)
                            .monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("quota.gauge.\(gauge.id)")
                }
            }
        }
    }

    // MARK: - Usage

    private func usageBody(_ source: QuotaSource) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if source.usage.isEmpty {
                Text("近 24 小时没有请求")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 2)
            } else {
                ForEach(Array(source.usage.enumerated()), id: \.element.id) { index, item in
                    if index > 0 {
                        Rectangle()
                            .fill(.primary.opacity(0.05))
                            .frame(height: 0.5)
                    }
                    usageRow(item)
                }
            }
            Text("提供方不提供额度接口，这里只有已用量")
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
                .padding(.top, 1)
        }
    }

    private func usageRow(_ item: QuotaUsage) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(item.model)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(QuotaFormat.count(item.requests)) 次")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary)
                        .monospacedDigit()
                    Text(item.period)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }
                .fixedSize()
            }
            HStack(alignment: .center, spacing: 6) {
                Text("输入 \(QuotaFormat.tokens(item.inputTokens)) · 输出 \(QuotaFormat.tokens(item.outputTokens))")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                Spacer(minLength: 4)
                if item.failures > 0 {
                    HStack(spacing: 3) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(.orange)
                        Text("失败 \(QuotaFormat.count(item.failures))")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    .fixedSize()
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Notices & Problem Rows

    private func noticeRow(_ notice: QuotaNotice) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: noticeIcon(notice.level))
                .font(.system(size: 10))
                .foregroundStyle(noticeTint(notice.level))
                .padding(.top, 1.5)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(notice.model)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text("·")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                    Text(notice.status)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.primary)
                }
                if let detail = notice.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.055)))
        .accessibilityElement(children: .combine)
    }

    private func noticeIcon(_ level: QuotaLevel) -> String {
        switch level {
        case .critical: return "exclamationmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .healthy: return "checkmark.circle.fill"
        case .unknown: return "info.circle.fill"
        }
    }

    private func noticeTint(_ level: QuotaLevel) -> Color {
        switch level {
        case .critical: return .red
        case .warning: return .orange
        case .healthy: return Palette.gpu
        case .unknown: return .secondary
        }
    }

    private func problemRow(icon: String, tint: Color, message: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 11))
                .foregroundStyle(tint)
                .padding(.top, 1)
            Text(message)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private func staleStatusBanner(icon: String, tint: Color, title: String, detail: String?, updatedAt: Date) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .center, spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.primary)
                Spacer(minLength: 4)
                Text("显示 \(QuotaFormat.clock(updatedAt)) 的数据")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            if let detail, !detail.isEmpty {
                Text(detail)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 15)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.primary.opacity(0.06)))
        .accessibilityElement(children: .combine)
    }

}

// MARK: - Conversation Section

/// The refresh icon of the quota page, which also turns while the conversation records are read
/// behind the figures they replace.
private struct ReadingRefreshIcon: View {
    let quotaRefreshing: Bool
    @ObservedObject var conversation: ConversationStore

    var body: some View {
        SpinningRefreshIcon(spinning: quotaRefreshing || conversation.reading)
    }
}

private struct ConversationSection: View {
    @ObservedObject var store: ConversationStore

    private var report: ConversationReport { store.report }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                Text("对话消耗")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Picker("统计周期", selection: Binding(
                    get: { store.report.period },
                    set: { store.setPeriod($0) }
                )) {
                    ForEach(ConversationPeriod.allCases) { period in
                        Text(period.title).tag(period)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 124)
                .accessibilityIdentifier("conversation.period")
            }
            .padding(.horizontal, 2)

            VStack(alignment: .leading, spacing: 10) {
                if let pace = store.pace {
                    ConversationPaceStrip(state: pace)
                    Rectangle()
                        .fill(.primary.opacity(0.06))
                        .frame(height: 0.5)
                }

                stateBody

                if !report.problems.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(report.problems.enumerated()), id: \.offset) { _, problem in
                            HStack(alignment: .top, spacing: 5) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(.orange)
                                    .padding(.top, 1.5)
                                Text(problem)
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }

                if !report.footnotes.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(report.footnotes.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.065)))
        }
        .accessibilityIdentifier("conversation.section")
    }

    @ViewBuilder
    private var stateBody: some View {
        switch report.state {
        case .ready:
            if let cost = report.cost {
                costHeader(cost)
                if report.period == .week {
                    ConversationDailyChart(days: cost.days)
                }
            }

            Text("\(QuotaFormat.count(report.sessionCount)) 个会话 · 输入 \(QuotaFormat.tokens(report.totalInput)) · 输出 \(QuotaFormat.tokens(report.totalOutput)) · 缓存读 \(QuotaFormat.tokens(report.totalCacheRead))")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("conversation.summary")

            let groups = report.groupedModels
            if !groups.isEmpty {
                let showCost = report.cost != nil
                VStack(alignment: .leading, spacing: 11) {
                    ForEach(Array(groups.enumerated()), id: \.element.app) { index, group in
                        if index > 0 {
                            Rectangle()
                                .fill(.primary.opacity(0.06))
                                .frame(height: 0.5)
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            Text(group.app.title)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                            ForEach(group.models) { row in
                                modelRow(row, showCost: showCost)
                            }
                        }
                    }
                }
            }

            if let cost = report.cost, !cost.notes.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(cost.notes.enumerated()), id: \.offset) { _, note in
                        HStack(alignment: .top, spacing: 5) {
                            Image(systemName: "info.circle")
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                                .padding(.top, 1.5)
                            Text(note)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }

        case .loading:
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.75)
                    .frame(width: 12, height: 12)
                Text("正在统计本地会话…")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)

        case .empty:
            VStack(alignment: .leading, spacing: 4) {
                Text(report.period == .today ? "今天没有可统计的会话记录。" : "近 7 天没有可统计的会话记录。")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.primary)
                Text("可统计 Claude Code、Codex、Antigravity、dsh 的本机会话记录。")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 2)

        case .unavailable(let hint):
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "info.circle")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.top, 1)
                Text(hint)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 2)
            .accessibilityElement(children: .combine)
        }
    }

    private func costHeader(_ cost: ConversationCost) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(report.period == .today ? "今日折算费用" : "近 7 天折算费用")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(ConversationFormat.cost(cost.total, atLeast: cost.isPartial))
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("conversation.cost.total")
                Spacer(minLength: 4)
                Text("按官方 API 标价")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func modelRow(_ row: ConversationModelUsage, showCost: Bool) -> some View {
        let countText: String = {
            if let turns = row.turns {
                return "会话 \(QuotaFormat.count(row.sessions)) · 轮次 \(QuotaFormat.count(turns))"
            }
            return "会话 \(QuotaFormat.count(row.sessions))"
        }()
        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(row.model)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                if showCost {
                    modelCostView(row)
                } else {
                    Text(countText)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .fixedSize()
                }
            }
            if showCost {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("输入 \(QuotaFormat.tokens(row.inputTokens)) · 输出 \(QuotaFormat.tokens(row.outputTokens)) · 缓存 \(QuotaFormat.tokens(row.cacheReadTokens))")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.9)
                    Spacer(minLength: 4)
                    Text(countText)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .fixedSize()
                }
            } else {
                Text("输入 \(QuotaFormat.tokens(row.inputTokens)) · 输出 \(QuotaFormat.tokens(row.outputTokens)) · 缓存 \(QuotaFormat.tokens(row.cacheReadTokens))")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(rowIdentifier(row))
    }

    @ViewBuilder
    private func modelCostView(_ row: ConversationModelUsage) -> some View {
        switch row.pricing {
        case .full:
            Text(ConversationFormat.cost(row.costUSD ?? 0))
                .font(.system(size: 11))
                .foregroundStyle(.primary)
                .monospacedDigit()
                .fixedSize()
        case .partial:
            Text(ConversationFormat.cost(row.costUSD ?? 0, atLeast: true))
                .font(.system(size: 11))
                .foregroundStyle(.primary)
                .monospacedDigit()
                .fixedSize()
                .help("部分 token 没有公开的官方价格，未计入")
        case .none:
            Text("未定价")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .fixedSize()
        }
    }

    private func rowIdentifier(_ row: ConversationModelUsage) -> String {
        let safeModel = row.model.replacingOccurrences(of: " ", with: "-")
        return "conversation.row.\(row.app.rawValue).\(safeModel)"
    }
}

private struct ConversationPaceStrip: View {
    let state: ConversationPaceState

    @MainActor
    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    var body: some View {
        Group {
            switch state {
            case .ready(let pace):
                readyBody(pace)
            case .loading:
                VStack(alignment: .leading, spacing: 6) {
                    paceTitleLabel
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.75)
                            .frame(width: 12, height: 12)
                        Text("正在读取最近 10 分钟的请求…")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 1)
                }
            case .idle:
                VStack(alignment: .leading, spacing: 5) {
                    paceTitleLabel
                    VStack(alignment: .leading, spacing: 3) {
                        Text("最近 10 分钟没有请求")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.primary)
                        Text("面板打开期间每 30 秒更新。")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            case .unavailable(let hint):
                VStack(alignment: .leading, spacing: 6) {
                    paceTitleLabel
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "info.circle")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .padding(.top, 1)
                        Text(hint)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .accessibilityIdentifier("conversation.pace")
    }

    private var paceTitleLabel: some View {
        Text("最近 10 分钟")
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.secondary)
    }

    private static let unmeasurableDecodeHelp = "回复太短或一次性到达，测不出解码速度。"

    private func readyBody(_ pace: ConversationPace) -> some View {
        let untimedOnly = pace.timedRequests == 0
        let unmeasurableDecode = pace.timedRequests > 0 && pace.tokensPerSecond == nil
        return VStack(alignment: .leading, spacing: 8) {
            headerRow(pace)

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top, spacing: 10) {
                    statColumn(
                        label: "速度",
                        value: ConversationFormat.tokensPerMinute(pace.outputTokensPerMinute),
                        caption: "输出 token / 分钟",
                        help: "最近 10 分钟内所有请求的输出 token，平均到每分钟。",
                        identifier: "conversation.pace.speed"
                    )
                    statColumn(
                        label: "TTFT",
                        value: ConversationFormat.latency(ms: untimedOnly ? nil : pace.firstTokenMs),
                        caption: untimedOnly ? nil : "首 token 延迟 · 中位数",
                        help: "从发出请求到收到第一个 token 的时间，取中位数。",
                        identifier: "conversation.pace.ttft"
                    )
                    statColumn(
                        label: "解码速度",
                        value: ConversationFormat.tokensPerSecond(untimedOnly ? nil : pace.tokensPerSecond),
                        caption: untimedOnly ? nil : "token / 秒",
                        help: "收到第一个 token 之后每秒生成的 token 数，按输出长度加权。",
                        valueHelp: unmeasurableDecode ? Self.unmeasurableDecodeHelp : nil,
                        identifier: "conversation.pace.decode"
                    )
                }

                // Only the gateway leaves requests untimed; an application's own records are explained by the source line.
                if untimedOnly, pace.source == .gateway {
                    Text("\(pace.requests) 次请求都没有计时记录：非流式请求不记录首 token。")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if pace.models.count >= 2 {
                let duplicatedNames = duplicateModelNames(in: pace.models)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(pace.models) { model in
                        modelLine(model, showApp: duplicatedNames.contains(model.model))
                    }
                }
            }

            Text(pace.sourceNote)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func headerRow(_ pace: ConversationPace) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            paceTitleLabel
            Spacer(minLength: 4)
            Text(headerSummary(pace))
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
        }
    }

    private func headerSummary(_ pace: ConversationPace) -> String {
        let time = Self.timeFormatter.string(from: pace.updatedAt)
        if pace.timedRequests < pace.requests {
            return "\(pace.requests) 次请求 · \(pace.timedRequests) 次有计时 · \(time) 更新"
        }
        return "\(pace.requests) 次请求 · \(time) 更新"
    }

    private func statColumn(label: String, value: String, caption: String?, help: String,
                            valueHelp: String? = nil, identifier: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            if let valueHelp {
                Text(value)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.primary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .help(valueHelp)
            } else {
                Text(value)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.primary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            if let caption {
                Text(caption)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .help(help)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }

    private func duplicateModelNames(in models: [ConversationPace.Model]) -> Set<String> {
        var appsByModel: [String: Set<ConversationApp>] = [:]
        for item in models {
            appsByModel[item.model, default: []].insert(item.app)
        }
        return Set(appsByModel.compactMap { $0.value.count > 1 ? $0.key : nil })
    }

    @ViewBuilder
    private func modelLine(_ model: ConversationPace.Model, showApp: Bool) -> some View {
        let nameText: Text = {
            let modelText = Text(model.model)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundColor(.primary)
            guard showApp else { return modelText }
            return Text("\(model.app.title) ")
                .font(.system(size: 10.5))
                .foregroundColor(.secondary) + modelText
        }()

        let row = HStack(alignment: .firstTextBaseline, spacing: 8) {
            nameText
                .lineLimit(2)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            Text(modelMetricsText(model))
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
                .layoutPriority(1)
        }
        .accessibilityElement(children: .combine)

        if model.timedRequests > 0 && model.tokensPerSecond == nil {
            row
                .contentShape(Rectangle())
                .help(Self.unmeasurableDecodeHelp)
        } else {
            row
        }
    }

    private func modelMetricsText(_ model: ConversationPace.Model) -> String {
        if model.timedRequests == 0 {
            return "\(model.requests) 次 · 无计时"
        }
        return "\(model.requests) 次 · TTFT \(ConversationFormat.latency(ms: model.firstTokenMs)) · 解码 \(ConversationFormat.tokensPerSecond(model.tokensPerSecond))"
    }
}

private struct ConversationDailyChart: View {
    let days: [ConversationDay]

    private let plotHeight: CGFloat = 44
    private let labelHeight: CGFloat = 13

    private var maxCost: Double {
        days.map(\.costUSD).max() ?? 0
    }

    private var maxIndex: Int? {
        guard maxCost > 0 else { return nil }
        return days.enumerated().max { $0.element.costUSD < $1.element.costUSD }?.offset
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("每日折算")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)

            if maxCost <= 0 || days.isEmpty {
                Text("近 7 天没有可折算的费用")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else if maxCost < 0.005 {
                Text("近 7 天折算费用不足 $0.01")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                let lastIndex = days.count - 1
                let peakIndex = maxIndex
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
                        dayColumn(day: day, index: index, lastIndex: lastIndex, peakIndex: peakIndex)
                    }
                }
            }
        }
        .accessibilityIdentifier("conversation.cost.days")
    }

    private func shouldLabel(index: Int, lastIndex: Int, peakIndex: Int?) -> Bool {
        guard days[index].costUSD > 0 else { return false }
        if index == lastIndex { return true }
        guard let peakIndex, index == peakIndex else { return false }
        if peakIndex == lastIndex - 1 && days[lastIndex].costUSD > 0 { return false }
        return true
    }

    private func dayColumn(day: ConversationDay, index: Int, lastIndex: Int, peakIndex: Int?) -> some View {
        let isToday = index == lastIndex
        let costText = ConversationFormat.cost(day.costUSD)
        let dayLabel = isToday ? "今天" : ConversationFormat.day(day.date)
        let barHeight: CGFloat = day.costUSD > 0 ? max(1, plotHeight * CGFloat(day.costUSD / maxCost)) : 0
        let showValue = shouldLabel(index: index, lastIndex: lastIndex, peakIndex: peakIndex)

        return VStack(spacing: 0) {
            VStack(spacing: 2) {
                if showValue {
                    Text(costText)
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                if barHeight > 0 {
                    TopRoundedBar(cornerRadius: 4)
                        .fill(Color.primary.opacity(0.45))
                        .frame(width: 14, height: barHeight)
                }
            }
            .frame(height: plotHeight + labelHeight, alignment: .bottom)

            Rectangle()
                .fill(Color.primary.opacity(0.12))
                .frame(height: 0.5)

            Text(dayLabel)
                .font(.system(size: 9))
                .foregroundStyle(isToday ? .primary : .secondary)
                .monospacedDigit()
                .lineLimit(1)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .help("\(dayLabel) · \(costText)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityDayLabel(day.date))
        .accessibilityValue(costText)
    }

    private func accessibilityDayLabel(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.month, .day], from: date)
        return "\(parts.month ?? 0) 月 \(parts.day ?? 0) 日折算费用"
    }
}

private struct TopRoundedBar: Shape {
    let cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        let r = min(cornerRadius, rect.width / 2, rect.height)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        path.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.minY),
                          control: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + r),
                          control: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

// MARK: - Supporting Views

private struct QuotaMeterBar: View {
    let remaining: Double?
    let limitReached: Bool
    let level: QuotaLevel

    private var tint: Color {
        switch level {
        case .healthy: return Palette.cpu
        case .warning: return .orange
        case .critical: return .red
        case .unknown: return .secondary
        }
    }

    private var fillFraction: Double {
        guard !limitReached, let remaining, remaining.isFinite, remaining > 0 else { return 0 }
        return min(1, remaining)
    }

    var body: some View {
        GeometryReader { proxy in
            let height = proxy.size.height
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(tint.opacity(level == .unknown ? 0.14 : 0.17))
                Capsule()
                    .strokeBorder(tint.opacity(level == .critical ? 0.36 : 0.24), lineWidth: 0.65)
                if fillFraction > 0 {
                    Capsule()
                        .fill(tint.opacity(0.9))
                        .frame(width: min(width, max(height, width * fillFraction)))
                }
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

private struct SpinningRefreshIcon: View {
    let spinning: Bool
    @State private var angle: Double = 0

    var body: some View {
        Image(systemName: "arrow.clockwise")
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
            .rotationEffect(.degrees(angle))
            .onAppear { updateSpin(spinning) }
            .onChange(of: spinning) { updateSpin($0) }
    }

    private func updateSpin(_ active: Bool) {
        if active {
            withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) {
                angle = 360
            }
        } else {
            withAnimation(.easeOut(duration: 0.2)) {
                angle = 0
            }
        }
    }
}

// Minimalist 320px menu bar popover implementing DESIGN.md (Tearoom monochrome aesthetic).
// Rest state is silent; amber is reserved strictly for permission cues.

import AppKit
import ExteroCore
import SwiftUI

struct PopoverView: View {
    @ObservedObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerSection
            hairline
            contextSection
            if !model.permissionWarnings.isEmpty { permissionStrip }
            hairline
            todaySection
            if !model.recentEvents.isEmpty {
                hairline
                eventsSection
            }
            hairline
            footerSection
        }
        .frame(width: Theme.width)
        .background(Theme.bg)
    }

    private var headerSection: some View {
        HStack(spacing: 8) {
            Circle().fill(dotColor).frame(width: 7, height: 7)
            Text(model.stateLabel)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.ink)
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let elapsed = max(0, Int(context.date.timeIntervalSince(model.stateStartedAt)))
                Text(DisplayFormatting.formatElapsed(elapsed))
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(Theme.faint)
            }
            Spacer()
            Button(action: model.togglePause) {
                Image(systemName: model.isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.muted)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(model.isPaused ? "恢复采集" : "暂停采集")
        }
        .padding(.horizontal, Theme.padH)
        .padding(.vertical, Theme.padV)
        .background(Theme.railBg)
    }

    private var contextSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(model.state?.frontmostApp ?? "暂无活跃应用")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                Spacer()
                if !model.headerMetaLabel.isEmpty {
                    Text(model.headerMetaLabel)
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(Theme.faint)
                        .help(model.probeSummaryTooltip)
                }
            }
            if let title = model.state?.windowTitle, !title.isEmpty, title != model.state?.frontmostApp {
                Text(title)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
            }
            if !model.contextCues.isEmpty {
                Text(model.contextCues.joined(separator: " · "))
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, Theme.padH)
        .padding(.vertical, 10)
    }

    private var permissionStrip: some View {
        HStack(spacing: 6) {
            Circle().fill(Theme.warn).frame(width: 5, height: 5)
            let names = model.permissionWarnings.map { DisplayFormatting.permissionName($0.kind) }.joined(separator: "、")
            Text("需要授权：\(names)")
                .font(.system(size: 11))
                .foregroundStyle(Theme.warn)
            Spacer()
        }
        .padding(.horizontal, Theme.padH)
        .padding(.vertical, 7)
        .background(Theme.warnBg)
    }

    private var todaySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                sectionLabel("今日")
                Spacer()
                if model.summary.totalTrackedSeconds > 0 {
                    Text("已记录 \(DisplayFormatting.formatCompact(model.summary.totalTrackedSeconds)) · 切屏 \(model.summary.appSwitchCount) 次")
                        .font(.system(size: 10))
                        .monospacedDigit()
                        .foregroundStyle(Theme.faint)
                }
            }
            timelineBar
            HStack(spacing: 0) {
                metricCell("活跃", DisplayFormatting.formatCompact(model.summary.activeSeconds), tip: "有键鼠或语音操作的总时长")
                metricCell("通话", DisplayFormatting.formatCompact(model.summary.duplexAudioSeconds), tip: "麦克风与扬声器同时工作的双工通话/会议时长")
                metricCell("空闲", DisplayFormatting.formatCompact(model.summary.idleSeconds), tip: "未锁屏但超过 15 秒无操作，如阅读或等待")
                metricCell("离开", DisplayFormatting.formatCompact(model.summary.awaySeconds), tip: "锁屏、合盖或长时间静止离开工位")
            }
            if !model.topApps.isEmpty {
                topAppsList
            }
        }
        .padding(.horizontal, Theme.padH)
        .padding(.vertical, Theme.padV)
    }

    private var topAppsList: some View {
        let peak = max(1.0, model.topApps.first?.seconds ?? 1.0)
        return VStack(alignment: .leading, spacing: 5) {
            ForEach(model.topApps, id: \.app) { item in
                HStack(spacing: 8) {
                    Text(item.app)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                        .frame(width: 96, alignment: .leading)
                    GeometryReader { geo in
                        let w = max(2, geo.size.width * CGFloat(item.seconds / peak))
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.surfaceSubtle).frame(height: 3)
                            Capsule().fill(Theme.ink).frame(width: w, height: 3)
                        }
                        .frame(maxHeight: .infinity)
                    }
                    .frame(height: 12)
                    Text(DisplayFormatting.formatCompact(item.seconds))
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(Theme.muted)
                        .frame(width: 44, alignment: .trailing)
                }
            }
        }
        .padding(.top, 2)
    }

    private var timelineBar: some View {
        Canvas { context, size in
            let visible = Array(model.segments.suffix(60))
            let total = visible.reduce(0.0) { $0 + max(0, $1.durationSeconds) }
            guard !visible.isEmpty, total > 0, size.width > 0 else {
                context.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 3), with: .color(Theme.surfaceSubtle))
                return
            }
            var x: CGFloat = 0
            for seg in visible {
                let w = size.width * CGFloat(max(0, seg.durationSeconds) / total)
                context.fill(Path(CGRect(x: x, y: 0, width: max(0.5, w - (w > 2 ? 0.5 : 0)), height: size.height)), with: .color(segmentColor(seg)))
                x += w
            }
        }
        .frame(height: 6)
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .background(Theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 3))
        .help("绿：正在使用 · 灰：看屏空闲 · 浅灰：已离开")
    }

    private var eventsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionLabel("最近动态")
            ForEach(Array(model.recentEvents.enumerated()), id: \.offset) { _, evt in
                HStack(spacing: 8) {
                    Text(DisplayFormatting.formatClock(evt.timestamp))
                        .font(.system(size: 11, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Theme.faint)
                    Text(DisplayFormatting.eventLabel(evt.kind))
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.ink)
                    Spacer()
                    if let detail = model.formatEventDetail(evt.detail) {
                        Text(detail)
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.muted)
                            .lineLimit(1)
                    }
                }
            }
        }
        .padding(.horizontal, Theme.padH)
        .padding(.vertical, 10)
    }

    private var footerSection: some View {
        HStack(spacing: 12) {
            footerButton("详情") {
                openWindow(id: "detail")
                NSApp.activate(ignoringOtherApps: true)
            }
            footerButton("复制 JSON", action: model.copyStateJSON)
            footerButton("目录", action: model.openHomeFolder)
            Spacer()
            footerButton("退出") {
                model.shutdown()
                NSApplication.shared.terminate(nil)
            }
        }
        .padding(.horizontal, Theme.padH)
        .padding(.vertical, 9)
        .background(Theme.railBg)
    }

    private func sectionLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(Theme.faint)
    }

    private func footerButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.muted)
        }
        .buttonStyle(.plain)
    }

    private func metricCell(_ label: String, _ value: String, tip: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 10)).foregroundStyle(Theme.faint)
            Text(value).font(.system(size: 13, weight: .medium)).monospacedDigit().foregroundStyle(Theme.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(tip)
    }

    private var hairline: some View { Rectangle().fill(Theme.border).frame(height: 1) }

    private var dotColor: Color {
        if model.isPaused { return Theme.faint }
        if model.needsAttention { return Theme.warn }
        if model.state?.presence == .active { return Theme.accent }
        return model.state?.presence == .away ? Theme.faint : Theme.ink
    }

    private func segmentColor(_ seg: TimelineSegment) -> Color {
        switch seg.presence {
        case .active: return Theme.accent
        case .idle: return Theme.muted
        case .away, .carrying: return Theme.surfaceSubtle
        }
    }
}

// Minimalist 320px menu bar popover implementing DESIGN.md (Tearoom monochrome aesthetic).
// Rest state is silent; amber is reserved strictly for permission cues.

import AppKit
import ExteroCore
import SwiftUI

struct PopoverView: View {
    @ObservedObject var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @State private var didCopy = false
    @State private var copyResetTask: Task<Void, Never>?
    @State private var hoveredFooter: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerSection
            Theme.hairline
            contextSection
            if !model.permissionWarnings.isEmpty { permissionStrip }
            Theme.hairline
            todaySection
            if !model.recentEvents.isEmpty {
                Theme.hairline
                eventsSection
            }
            Theme.hairline
            footerSection
        }
        .frame(width: Theme.width)
        .background(Theme.bg)
    }

    private var headerSection: some View {
        HStack(spacing: 8) {
            Circle().fill(dotColor).frame(width: 7, height: 7)
            Text(model.stateLabel).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.ink)
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let elapsed = max(0, Int(context.date.timeIntervalSince(model.stateStartedAt)))
                Text(DisplayFormatting.formatElapsed(elapsed))
                    .font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.faint)
            }
            Spacer()
            Button(action: model.togglePause) {
                Image(systemName: model.isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.muted)
                    .frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(model.isPaused ? "恢复采集" : "暂停采集")
        }
        .padding(.horizontal, Theme.padH).padding(.vertical, Theme.padV).background(Theme.railBg)
    }

    private var contextSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(model.state?.frontmostApp ?? "暂无活跃应用")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.ink).lineLimit(1)
                Spacer()
                if !model.headerMetaLabel.isEmpty {
                    Text(model.headerMetaLabel)
                        .font(.system(size: 11)).monospacedDigit().foregroundStyle(Theme.faint)
                        .help(model.probeSummaryTooltip)
                }
            }
            if let title = model.state?.windowTitle, !title.isEmpty, title != model.state?.frontmostApp {
                Text(title).font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1)
            }
            if !model.contextCues.isEmpty {
                Text(model.contextCues.joined(separator: " · "))
                    .font(.system(size: 11)).monospacedDigit().foregroundStyle(Theme.muted).lineLimit(1)
            }
        }
        .padding(.horizontal, Theme.padH).padding(.vertical, 10)
    }

    private var permissionStrip: some View {
        Button {
            if let first = model.permissionWarnings.first { model.openPrivacySettings(for: first.kind) }
        } label: {
            HStack(spacing: 6) {
                Circle().fill(Theme.warn).frame(width: 5, height: 5)
                let names = model.permissionWarnings.map { DisplayFormatting.permissionName($0.kind) }.joined(separator: "、")
                Text("需要授权：\(names)").font(.system(size: 11)).foregroundStyle(Theme.warn).lineLimit(1)
                Spacer()
                Text("前往设置 ›").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.warn.opacity(0.85))
            }
            .padding(.horizontal, Theme.padH).padding(.vertical, 7)
            .background(Theme.warnBg).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var todaySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Theme.sectionLabel("今日")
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
                Theme.metricCell("活跃", DisplayFormatting.formatCompact(model.summary.activeSeconds))
                    .help("有键鼠或语音操作的总时长")
                Theme.metricCell("通话", DisplayFormatting.formatCompact(model.summary.duplexAudioSeconds))
                    .help("麦克风与扬声器同时工作的双工通话/会议时长")
                Theme.metricCell("空闲", DisplayFormatting.formatCompact(model.summary.idleSeconds))
                    .help("未锁屏但超过 15 秒无操作，如阅读或等待")
                Theme.metricCell("离开", DisplayFormatting.formatCompact(model.summary.awaySeconds))
                    .help("锁屏、合盖或长时间静止离开工位")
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
                Theme.appBarRow(name: item.app, seconds: item.seconds, peak: peak, nameWidth: 96, valueWidth: 44)
            }
        }
        .padding(.top, 2)
    }

    private var timelineBar: some View {
        Canvas { context, size in
            let runs = collapsedTimelineRuns()
            let total = runs.reduce(0.0) { $0 + $1.duration }
            guard !runs.isEmpty, total > 0, size.width > 0 else {
                context.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 3), with: .color(Theme.surfaceSubtle))
                return
            }
            var x: CGFloat = 0
            for run in runs {
                let w = size.width * CGFloat(run.duration / total)
                let drawW = max(0.5, w - (w > 2 ? 0.5 : 0))
                context.fill(Path(CGRect(x: x, y: 0, width: drawW, height: size.height)), with: .color(run.bucket.color))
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
            Theme.sectionLabel("最近动态")
            ForEach(Array(model.recentEvents.enumerated()), id: \.offset) { _, evt in
                Theme.eventRow(evt, label: model.eventLabel(for: evt.kind))
            }
        }
        .padding(.horizontal, Theme.padH)
        .padding(.vertical, 10)
    }

    private var footerSection: some View {
        HStack(spacing: 4) {
            footerButton("detail", title: "详情") {
                openWindow(id: "detail")
                NSApp.activate(ignoringOtherApps: true)
            }
            footerButton("copy", title: didCopy ? "已复制" : "复制 JSON", highlighted: didCopy, action: handleCopyJSON)
            footerButton("home", title: "目录", action: model.openHomeFolder)
            Spacer()
            footerButton("quit", title: "退出") {
                model.shutdown()
                NSApplication.shared.terminate(nil)
            }
        }
        .padding(.horizontal, Theme.padH - 6)
        .padding(.vertical, 6)
        .background(Theme.railBg)
    }

    private func handleCopyJSON() {
        model.copyStateJSON()
        didCopy = true
        copyResetTask?.cancel()
        copyResetTask = Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if !Task.isCancelled { didCopy = false }
        }
    }

    private func footerButton(_ id: String, title: String, highlighted: Bool = false, action: @escaping () -> Void) -> some View {
        let hovered = hoveredFooter == id
        return Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(highlighted ? Theme.accent : (hovered ? Theme.ink : Theme.muted))
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(hovered ? Theme.surfaceSubtle : .clear, in: RoundedRectangle(cornerRadius: 4))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering in
            hoveredFooter = isHovering ? id : (hoveredFooter == id ? nil : hoveredFooter)
        }
    }

    private var dotColor: Color {
        if model.isPaused { return Theme.faint }
        if model.needsAttention { return Theme.warn }
        if model.state?.presence == .active { return Theme.accent }
        return model.state?.presence == .away ? Theme.faint : Theme.ink
    }

    private enum BarBucket: Equatable {
        case active, idle, away
        init(_ presence: PresenceState) {
            self = presence == .active ? .active : (presence == .idle ? .idle : .away)
        }
        var color: Color {
            self == .active ? Theme.accent : (self == .idle ? Theme.muted : Theme.awayBar)
        }
    }

    private func collapsedTimelineRuns() -> [(bucket: BarBucket, duration: Double)] {
        var runs: [(bucket: BarBucket, duration: Double)] = []
        for seg in model.segments {
            let dur = max(0, seg.durationSeconds)
            guard dur > 0 else { continue }
            let bucket = BarBucket(seg.presence)
            if runs.last?.bucket == bucket {
                runs[runs.count - 1].duration += dur
            } else {
                runs.append((bucket, dur))
            }
        }
        return runs
    }
}

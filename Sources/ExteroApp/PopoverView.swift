// Minimalist 320px menu bar popover implementing DESIGN.md (Tearoom monochrome aesthetic).
// Rest state is silent; amber is reserved strictly for permission cues.

import AppKit
import ExteroCore
import SwiftUI

struct PopoverView: View {
    @ObservedObject var model: AppModel

    private static let clockFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm"
        return fmt
    }()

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
                Text(formatElapsed(elapsed))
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
            .help(model.isPaused ? "Resume sensing" : "Pause sensing")
        }
        .padding(.horizontal, Theme.padH)
        .padding(.vertical, Theme.padV)
        .background(Theme.railBg)
    }

    private var contextSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(model.state?.frontmostApp ?? "No active app")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                Spacer()
                if !model.headerMetaLabel.isEmpty {
                    Text(model.headerMetaLabel)
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(Theme.faint)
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
            let names = model.permissionWarnings.map { $0.kind.rawValue }.joined(separator: ", ")
            Text("Permission needed: \(names)")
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
                sectionLabel("TODAY")
                Spacer()
                if model.summary.totalTrackedSeconds > 0 {
                    Text("\(formatCompact(model.summary.totalTrackedSeconds)) · \(model.summary.appSwitchCount) sw")
                        .font(.system(size: 10))
                        .monospacedDigit()
                        .foregroundStyle(Theme.faint)
                }
            }
            timelineBar
            HStack(spacing: 0) {
                metricCell("Active", formatCompact(model.summary.activeSeconds))
                metricCell("Duplex", formatCompact(model.summary.duplexAudioSeconds))
                metricCell("Idle", formatCompact(model.summary.idleSeconds))
                metricCell("Away", formatCompact(model.summary.awaySeconds))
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
                    Text(formatCompact(item.seconds))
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
    }

    private var eventsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionLabel("RECENT")
            ForEach(Array(model.recentEvents.enumerated()), id: \.offset) { _, evt in
                HStack(spacing: 8) {
                    Text(Self.clockFormatter.string(from: evt.timestamp))
                        .font(.system(size: 11, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Theme.faint)
                    Text(eventLabel(evt.kind))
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
            footerButton("Copy JSON", action: model.copyStateJSON)
            footerButton("Open ~/.extero", action: model.openHomeFolder)
            Spacer()
            footerButton("Quit") {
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

    private func metricCell(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 10)).foregroundStyle(Theme.faint)
            Text(value).font(.system(size: 13, weight: .medium)).monospacedDigit().foregroundStyle(Theme.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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

    private func eventLabel(_ kind: EventKind) -> String {
        switch kind {
        case .userLeft: return "Left desk"
        case .userReturned: return "Returned"
        case .carryingStarted: return "Carrying"
        case .micStarted: return "Mic on"
        case .micEnded: return "Mic off"
        case .duplexAudioStarted: return "Duplex audio"
        case .duplexAudioEnded: return "Duplex ended"
        }
    }

    private func formatElapsed(_ seconds: Int) -> String {
        let h = seconds / 3600, m = (seconds % 3600) / 60, s = seconds % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    private func formatCompact(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600, m = (total % 3600) / 60
        return h > 0 ? "\(h)h\(String(format: "%02d", m))m" : "\(m)m"
    }
}

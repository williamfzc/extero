// Minimalist 320px menu bar popover implementing DESIGN.md (Tearoom monochrome aesthetic).
// Rest state is silent; amber is reserved strictly for permission cues.

import AppKit
import ExteroCore
import SwiftUI

struct PopoverView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerSection
            hairline
            contextSection
            if !model.permissionWarnings.isEmpty {
                permissionStrip
            }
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
            Circle()
                .fill(dotColor)
                .frame(width: 7, height: 7)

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

                if let s = model.state {
                    Text("\(s.activeProbes.count)/\(ProbeKind.allCases.count) probes")
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(Theme.faint)
                }
            }

            let cues = activeContextCues
            if !cues.isEmpty {
                Text(cues.joined(separator: " · "))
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
                Text("TODAY")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(Theme.faint)
                Spacer()
            }

            timelineBar

            HStack(spacing: 0) {
                metricCell("Active", formatCompact(model.summary.activeSeconds))
                metricCell("Idle", formatCompact(model.summary.idleSeconds))
                metricCell("Mic", formatCompact(model.summary.micSeconds))
                metricCell("Away", formatCompact(model.summary.awaySeconds))
            }
        }
        .padding(.horizontal, Theme.padH)
        .padding(.vertical, Theme.padV)
    }

    private static let clockFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm"
        return fmt
    }()

    private var timelineBar: some View {
        Canvas { context, size in
            let visible = Array(model.segments.suffix(60))
            let total = visible.reduce(0.0) { $0 + max(0, $1.durationSeconds) }
            guard !visible.isEmpty, total > 0, size.width > 0 else {
                let rect = CGRect(origin: .zero, size: size)
                context.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(Theme.surfaceSubtle))
                return
            }
            var x: CGFloat = 0
            for seg in visible {
                let w = size.width * CGFloat(max(0, seg.durationSeconds) / total)
                let rect = CGRect(x: x, y: 0, width: max(0.5, w - (w > 2 ? 0.5 : 0)), height: size.height)
                context.fill(Path(rect), with: .color(segmentColor(seg)))
                x += w
            }
        }
        .frame(height: 6)
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .background(Theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 3))
    }

    private var eventsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(model.recentEvents.enumerated()), id: \.offset) { _, evt in
                HStack(spacing: 8) {
                    Text(formatClock(evt.timestamp))
                        .font(.system(size: 11, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Theme.faint)
                    Text(eventLabel(evt.kind))
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.ink)
                    Spacer()
                    if let detail = evt.detail, !detail.isEmpty {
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

    private func footerButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.muted)
        }
        .buttonStyle(.plain)
    }

    private func metricCell(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(Theme.faint)
            Text(value)
                .font(.system(size: 13, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(Theme.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var hairline: some View {
        Rectangle().fill(Theme.border).frame(height: 1)
    }

    private var dotColor: Color {
        if model.isPaused { return Theme.faint }
        if model.needsAttention { return Theme.warn }
        if model.state?.presence == .active { return Theme.accent }
        return model.state?.presence == .away ? Theme.faint : Theme.ink
    }

    private var activeContextCues: [String] {
        guard let s = model.state else { return [] }
        var items: [String] = []
        if s.place != .unknown { items.append(s.place.rawValue) }
        if s.audioMode != .none {
            let shortClient = s.micClients.first?.split(separator: ".").last.map(String.init)
            if let shortClient, s.audioMode == .micInput || s.audioMode == .duplex {
                items.append("\(s.audioMode.rawValue):\(shortClient)")
            } else {
                items.append(s.audioMode.rawValue)
            }
        }
        if s.posture != .unknown { items.append(s.posture.rawValue) }
        if let lid = s.lidAngleDeg { items.append(String(format: "%.0f°", lid)) }
        if let lux = s.ambientLight { items.append(String(format: "%.0f lux", lux)) }
        if let rssi = s.bleRSSI { items.append("\(rssi) dBm") }
        return items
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
        case .micStarted: return "Mic started"
        case .micEnded: return "Mic ended"
        case .duplexAudioStarted: return "Duplex audio started"
        case .duplexAudioEnded: return "Duplex audio ended"
        }
    }

    private func formatElapsed(_ seconds: Int) -> String {
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        let s = seconds % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%02d:%02d", m, s)
    }

    private func formatCompact(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600
        let m = (total % 3600) / 60
        if h > 0 { return "\(h)h\(String(format: "%02d", m))m" }
        return "\(m)m"
    }

    private func formatClock(_ date: Date) -> String {
        Self.clockFormatter.string(from: date)
    }
}

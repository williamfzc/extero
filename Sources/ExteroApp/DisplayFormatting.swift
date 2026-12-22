// Shared plain-Chinese display labels, client-name mapping, and time formatters for ExteroApp.
// Keeps AppModel, PopoverView, and DetailWindowView concise and consistent without altering raw JSON.

import ExteroCore
import Foundation

enum DisplayFormatting {
    static let clockFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm"
        return fmt
    }()

    static func formatClock(_ date: Date) -> String {
        clockFormatter.string(from: date)
    }

    static func formatElapsed(_ seconds: Int) -> String {
        let h = seconds / 3600, m = (seconds % 3600) / 60, s = seconds % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    static func formatCompact(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600, m = (total % 3600) / 60
        return h > 0 ? "\(h)h\(String(format: "%02d", m))m" : "\(m)m"
    }

    static func formatDuration(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        if h > 0 { return String(format: "%dh%02dm", h, m) }
        if m > 0 { return String(format: "%dm%02ds", m, s) }
        return "\(s)s"
    }

    static func presenceLabel(_ presence: PresenceState) -> String {
        switch presence {
        case .active: "活跃"
        case .idle: "空闲"
        case .carrying: "移动"
        case .away: "离开"
        }
    }

    static func probeDisplayName(_ kind: ProbeKind) -> String {
        switch kind {
        case .workspace: "窗口"; case .input: "输入"; case .audio: "音频"; case .imu: "运动"
        case .lid: "开合角"; case .als: "环境光"; case .airpods: "AirPods"; case .ble: "蓝牙"
        }
    }

    static func permissionName(_ kind: ProbeKind) -> String {
        switch kind {
        case .ble: "蓝牙"; case .airpods: "运动与健身"; case .imu, .lid, .als: "输入监控"
        case .workspace, .input: "辅助功能"; case .audio: "音频"
        }
    }

    static func eventLabel(_ kind: EventKind) -> String {
        switch kind {
        case .userLeft: "离开工位"; case .userReturned: "回到工位"; case .carryingStarted: "拿起电脑"
        case .micStarted: "开始用麦"; case .micEnded: "结束用麦"
        case .duplexAudioStarted: "开始通话"; case .duplexAudioEnded: "通话结束"
        }
    }

    static func friendlyClientName(_ bundleId: String) -> String {
        let lower = bundleId.lowercased()
        let known: [(String, String)] = [
            ("lark.iron", "飞书会议"), ("com.electron.lark", "飞书"), ("doubaoime", "豆包语音"),
            ("163music", "网易云音乐"), ("qqmusic", "QQ 音乐"), ("spotify", "Spotify"),
            ("tencent.meeting", "腾讯会议"), ("zoom", "Zoom"), ("teams", "Teams"),
            ("facetime", "FaceTime"), ("avconferenced", "FaceTime"), ("voicememos", "语音备忘录"), ("chrome", "Chrome")
        ]
        if let match = known.first(where: { lower.contains($0.0) }) { return match.1 }
        let parts = bundleId.split(separator: ".").map(String.init)
        guard let last = parts.last else { return bundleId }
        return (["iron", "helper", "client", "mac", "app"].contains(last.lowercased()) && parts.count >= 2) ? "\(parts[parts.count - 2]).\(last)" : last
    }

    static func formatEventDetail(_ detail: String?) -> String? {
        guard let detail, !detail.isEmpty else { return nil }
        return detail.split(separator: ",").map { friendlyClientName(String($0)) }.joined(separator: "、")
    }

    static func audioCue(mode: AudioMode, micClients: [String], outputClients: [String]) -> String? {
        switch mode {
        case .duplex: return micClients.first.map { "通话 · \(friendlyClientName($0))" } ?? "通话"
        case .micInput:
            guard let first = micClients.first else { return "用麦" }
            let lower = first.lowercased()
            let prefix = (lower.contains("inputmethod") || lower.contains("dictation")) ? "语音" : "用麦"
            return "\(prefix) · \(friendlyClientName(first))"
        case .playback: return outputClients.first.map { "播放 · \(friendlyClientName($0))" } ?? "播放"
        case .none: return nil
        }
    }

    static func filterDisplayEvents(_ events: [StateEvent]) -> [StateEvent] {
        let duplexTimes = Set(events.filter { $0.kind == .duplexAudioStarted || $0.kind == .duplexAudioEnded }.map(\.timestamp))
        var hideNextMicEnd = false
        return events.filter { evt in
            if evt.kind == .micStarted {
                let clients = (evt.detail ?? "").split(separator: ",").map { $0.lowercased() }
                let hide = (!clients.isEmpty && clients.allSatisfy { $0.contains("inputmethod") || $0.contains("dictation") }) || duplexTimes.contains(evt.timestamp)
                hideNextMicEnd = hide
                return !hide
            }
            if evt.kind == .micEnded {
                let hide = hideNextMicEnd || duplexTimes.contains(evt.timestamp)
                hideNextMicEnd = false
                return !hide
            }
            return true
        }
    }
}

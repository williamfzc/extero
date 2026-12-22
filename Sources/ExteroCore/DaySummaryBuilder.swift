// Pure aggregator converting a day's merged segments and events into a factual DaySummary.
// Lives in ExteroCore and is shared by CLI, MCP, and menu bar UI.

import Foundation

public struct AppDuration: Codable, Sendable, Equatable {
    public var app: String
    public var seconds: Double

    public init(app: String, seconds: Double) {
        self.app = app
        self.seconds = seconds
    }
}

public struct DaySummary: Codable, Sendable, Equatable {
    public var date: String
    public var totalTrackedSeconds: Double
    public var activeSeconds: Double
    public var idleSeconds: Double
    public var awaySeconds: Double
    public var micSeconds: Double
    public var duplexAudioSeconds: Double
    public var appSwitchCount: Int
    public var topApps: [AppDuration]
    public var eventCounts: [String: Int]
    public var activeProbes: [ProbeKind]

    public init(
        date: String,
        totalTrackedSeconds: Double = 0,
        activeSeconds: Double = 0,
        idleSeconds: Double = 0,
        awaySeconds: Double = 0,
        micSeconds: Double = 0,
        duplexAudioSeconds: Double = 0,
        appSwitchCount: Int = 0,
        topApps: [AppDuration] = [],
        eventCounts: [String: Int] = [:],
        activeProbes: [ProbeKind] = []
    ) {
        self.date = date
        self.totalTrackedSeconds = totalTrackedSeconds
        self.activeSeconds = activeSeconds
        self.idleSeconds = idleSeconds
        self.awaySeconds = awaySeconds
        self.micSeconds = micSeconds
        self.duplexAudioSeconds = duplexAudioSeconds
        self.appSwitchCount = appSwitchCount
        self.topApps = topApps
        self.eventCounts = eventCounts
        self.activeProbes = activeProbes
    }
}

public enum DaySummaryBuilder {
    public static func build(
        date: String,
        segments: [TimelineSegment],
        events: [StateEvent],
        activeProbes: [ProbeKind] = []
    ) -> DaySummary {
        var total = 0.0
        var active = 0.0
        var idle = 0.0
        var away = 0.0
        var mic = 0.0
        var duplex = 0.0
        var appTotals: [String: Double] = [:]
        var appSwitches = 0
        var lastApp: String?

        for seg in segments {
            let dur = seg.durationSeconds
            total += dur

            switch seg.presence {
            case .active:
                active += dur
            case .idle:
                idle += dur
            case .away, .carrying:
                away += dur
            }

            if seg.audioMode == .micInput || seg.audioMode == .duplex {
                mic += dur
            }
            if seg.audioMode == .duplex {
                duplex += dur
            }

            if seg.presence == .away || seg.presence == .carrying {
                lastApp = nil
            } else if let app = seg.frontmostApp, !app.isEmpty {
                appTotals[app, default: 0] += dur
                if let prev = lastApp, prev != app {
                    appSwitches += 1
                }
                lastApp = app
            }
        }

        let topApps = appTotals
            .map { AppDuration(app: $0.key, seconds: $0.value) }
            .sorted { $0.seconds != $1.seconds ? $0.seconds > $1.seconds : $0.app < $1.app }
            .prefix(8)

        var eventCounts: [String: Int] = [:]
        for evt in events {
            eventCounts[evt.kind.rawValue, default: 0] += 1
        }

        return DaySummary(
            date: date,
            totalTrackedSeconds: total,
            activeSeconds: active,
            idleSeconds: idle,
            awaySeconds: away,
            micSeconds: mic,
            duplexAudioSeconds: duplex,
            appSwitchCount: appSwitches,
            topApps: Array(topApps),
            eventCounts: eventCounts,
            activeProbes: activeProbes
        )
    }
}

// Pure aggregator converting a day's merged segments and events into a structured DaySummary.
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
    public var effectiveSeconds: Double
    public var flowSeconds: Double
    public var readingSeconds: Double
    public var meetingSeconds: Double
    public var distractionSeconds: Double
    public var awaySeconds: Double
    public var longestFlowSeconds: Double
    public var appSwitchCount: Int
    public var topApps: [AppDuration]
    public var eventCounts: [String: Int]
    public var activeProbes: [ProbeKind]

    public init(
        date: String,
        totalTrackedSeconds: Double = 0,
        effectiveSeconds: Double = 0,
        flowSeconds: Double = 0,
        readingSeconds: Double = 0,
        meetingSeconds: Double = 0,
        distractionSeconds: Double = 0,
        awaySeconds: Double = 0,
        longestFlowSeconds: Double = 0,
        appSwitchCount: Int = 0,
        topApps: [AppDuration] = [],
        eventCounts: [String: Int] = [:],
        activeProbes: [ProbeKind] = []
    ) {
        self.date = date
        self.totalTrackedSeconds = totalTrackedSeconds
        self.effectiveSeconds = effectiveSeconds
        self.flowSeconds = flowSeconds
        self.readingSeconds = readingSeconds
        self.meetingSeconds = meetingSeconds
        self.distractionSeconds = distractionSeconds
        self.awaySeconds = awaySeconds
        self.longestFlowSeconds = longestFlowSeconds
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
        var flow = 0.0
        var reading = 0.0
        var meeting = 0.0
        var distraction = 0.0
        var away = 0.0
        var effective = 0.0
        var longestFlow = 0.0
        var appTotals: [String: Double] = [:]
        var appSwitches = 0
        var lastApp: String?

        for seg in segments {
            let dur = seg.durationSeconds
            total += dur

            switch seg.presence {
            case .activeDesk:
                effective += dur
                if seg.activity == .flow {
                    flow += dur
                    longestFlow = max(longestFlow, dur)
                }
            case .reading:
                reading += dur
                effective += dur
            case .meeting:
                meeting += dur
                effective += dur
            case .phoneDistraction:
                distraction += dur
            case .away, .carrying:
                away += dur
            case .talkingNearby, .resting:
                break
            }

            if seg.presence != .away && seg.presence != .carrying,
               let app = seg.frontmostApp, !app.isEmpty {
                appTotals[app, default: 0] += dur
                if let prev = lastApp, prev != app {
                    appSwitches += 1
                }
                lastApp = app
            }
        }

        let topApps = appTotals
            .map { AppDuration(app: $0.key, seconds: $0.value) }
            .sorted { $0.seconds > $1.seconds }
            .prefix(8)

        var eventCounts: [String: Int] = [:]
        for evt in events {
            eventCounts[evt.kind.rawValue, default: 0] += 1
        }

        return DaySummary(
            date: date,
            totalTrackedSeconds: total,
            effectiveSeconds: effective,
            flowSeconds: flow,
            readingSeconds: reading,
            meetingSeconds: meeting,
            distractionSeconds: distraction,
            awaySeconds: away,
            longestFlowSeconds: longestFlow,
            appSwitchCount: appSwitches,
            topApps: Array(topApps),
            eventCounts: eventCounts,
            activeProbes: activeProbes
        )
    }
}

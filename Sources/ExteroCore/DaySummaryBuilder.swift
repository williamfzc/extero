// Pure aggregators converting segments and events into DaySummary, RangeSummary, and HourlyBucket views.
// Lives in ExteroCore and is shared by CLI, MCP, and menu bar/history UI.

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
        date: String, totalTrackedSeconds: Double = 0, activeSeconds: Double = 0,
        idleSeconds: Double = 0, awaySeconds: Double = 0, micSeconds: Double = 0,
        duplexAudioSeconds: Double = 0, appSwitchCount: Int = 0,
        topApps: [AppDuration] = [], eventCounts: [String: Int] = [:],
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

public struct RangeSummary: Codable, Sendable, Equatable {
    public var startDate: String
    public var endDate: String
    public var daysCount: Int
    public var trackedDays: Int
    public var totalTrackedSeconds: Double
    public var activeSeconds: Double
    public var idleSeconds: Double
    public var awaySeconds: Double
    public var micSeconds: Double
    public var duplexAudioSeconds: Double
    public var appSwitchCount: Int
    public var topApps: [AppDuration]
    public var eventCounts: [String: Int]
    public var days: [DaySummary]

    public init(
        startDate: String, endDate: String, daysCount: Int, trackedDays: Int,
        totalTrackedSeconds: Double, activeSeconds: Double, idleSeconds: Double,
        awaySeconds: Double, micSeconds: Double, duplexAudioSeconds: Double,
        appSwitchCount: Int, topApps: [AppDuration], eventCounts: [String: Int],
        days: [DaySummary]
    ) {
        self.startDate = startDate; self.endDate = endDate
        self.daysCount = daysCount; self.trackedDays = trackedDays
        self.totalTrackedSeconds = totalTrackedSeconds; self.activeSeconds = activeSeconds
        self.idleSeconds = idleSeconds; self.awaySeconds = awaySeconds
        self.micSeconds = micSeconds; self.duplexAudioSeconds = duplexAudioSeconds
        self.appSwitchCount = appSwitchCount; self.topApps = topApps
        self.eventCounts = eventCounts; self.days = days
    }
}

public struct HourlyBucket: Codable, Sendable, Equatable {
    public var hour: Int
    public var activeSeconds: Double
    public var idleSeconds: Double
    public var awaySeconds: Double
    public var duplexSeconds: Double
}

public enum DaySummaryBuilder {
    public static func build(
        date: String,
        segments: [TimelineSegment],
        events: [StateEvent],
        activeProbes: [ProbeKind] = []
    ) -> DaySummary {
        var total = 0.0, active = 0.0, idle = 0.0, away = 0.0, mic = 0.0, duplex = 0.0
        var appTotals: [String: Double] = [:]
        var appSwitches = 0
        var lastApp: String?

        for seg in segments {
            let dur = seg.durationSeconds
            total += dur
            switch seg.presence {
            case .active: active += dur
            case .idle: idle += dur
            case .away, .carrying: away += dur
            }
            if seg.audioMode == .micInput || seg.audioMode == .duplex { mic += dur }
            if seg.audioMode == .duplex { duplex += dur }
            if seg.presence == .away || seg.presence == .carrying {
                lastApp = nil
            } else if let app = seg.frontmostApp, !app.isEmpty {
                appTotals[app, default: 0] += dur
                if let prev = lastApp, prev != app { appSwitches += 1 }
                lastApp = app
            }
        }

        let topApps = appTotals
            .map { AppDuration(app: $0.key, seconds: $0.value) }
            .sorted { $0.seconds != $1.seconds ? $0.seconds > $1.seconds : $0.app < $1.app }
            .prefix(8)

        var eventCounts: [String: Int] = [:]
        for evt in events { eventCounts[evt.kind.rawValue, default: 0] += 1 }

        return DaySummary(
            date: date, totalTrackedSeconds: total, activeSeconds: active,
            idleSeconds: idle, awaySeconds: away, micSeconds: mic,
            duplexAudioSeconds: duplex, appSwitchCount: appSwitches,
            topApps: Array(topApps), eventCounts: eventCounts, activeProbes: activeProbes
        )
    }

    public static func recentDates(endingAt: Date = Date(), days: Int, calendar: Calendar = .current) -> [String] {
        let clamped = max(1, min(90, days))
        let endDay = calendar.startOfDay(for: endingAt)
        return (0..<clamped).reversed().compactMap { offset in
            calendar.date(byAdding: .day, value: -offset, to: endDay).map { TimelineStore.dateString(for: $0, calendar: calendar) }
        }
    }

    public static func dateFromString(_ string: String, calendar: Calendar = .current) -> Date? {
        guard TimelineStore.isValidDateString(string) else { return nil }
        let parts = string.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var comps = DateComponents()
        comps.year = parts[0]; comps.month = parts[1]; comps.day = parts[2]
        return calendar.date(from: comps)
    }

    public static func datesBetween(start: String, end: String, calendar: Calendar = .current) -> [String] {
        guard let startDate = dateFromString(start, calendar: calendar),
              let endDate = dateFromString(end, calendar: calendar),
              startDate <= endDate else {
            return []
        }
        var dates: [String] = []
        var cursor = startDate
        while cursor <= endDate && dates.count < 90 {
            dates.append(TimelineStore.dateString(for: cursor, calendar: calendar))
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }
        return dates
    }

    public static func aggregate(days: [DaySummary], appTotals explicitAppTotals: [String: Double]? = nil) -> RangeSummary {
        var appTotals = explicitAppTotals ?? [:]
        var eventCounts: [String: Int] = [:]
        var total = 0.0, active = 0.0, idle = 0.0, away = 0.0, mic = 0.0, duplex = 0.0
        var switches = 0, trackedDays = 0

        for day in days {
            if day.totalTrackedSeconds > 0 { trackedDays += 1 }
            total += day.totalTrackedSeconds
            active += day.activeSeconds
            idle += day.idleSeconds
            away += day.awaySeconds
            mic += day.micSeconds
            duplex += day.duplexAudioSeconds
            switches += day.appSwitchCount
            if explicitAppTotals == nil {
                for item in day.topApps { appTotals[item.app, default: 0] += item.seconds }
            }
            for (k, v) in day.eventCounts { eventCounts[k, default: 0] += v }
        }

        let topApps = appTotals
            .map { AppDuration(app: $0.key, seconds: $0.value) }
            .sorted { $0.seconds != $1.seconds ? $0.seconds > $1.seconds : $0.app < $1.app }
            .prefix(12)

        return RangeSummary(
            startDate: days.first?.date ?? "",
            endDate: days.last?.date ?? "",
            daysCount: days.count,
            trackedDays: trackedDays,
            totalTrackedSeconds: total,
            activeSeconds: active,
            idleSeconds: idle,
            awaySeconds: away,
            micSeconds: mic,
            duplexAudioSeconds: duplex,
            appSwitchCount: switches,
            topApps: Array(topApps),
            eventCounts: eventCounts,
            days: days
        )
    }

    public static func buildRange(
        dates: [String],
        store: TimelineStore,
        liveToday: (date: String, segments: [TimelineSegment], events: [StateEvent])? = nil
    ) -> RangeSummary {
        var summaries: [DaySummary] = []
        var appTotals: [String: Double] = [:]

        for date in dates {
            let segments: [TimelineSegment]
            let events: [StateEvent]
            if let live = liveToday, live.date == date {
                segments = live.segments
                events = live.events
            } else {
                let day = store.loadDay(dateString: date)
                segments = day.segments
                events = day.events
            }
            summaries.append(build(date: date, segments: segments, events: events))
            for seg in segments where seg.presence != .away && seg.presence != .carrying {
                if let app = seg.frontmostApp, !app.isEmpty {
                    appTotals[app, default: 0] += seg.durationSeconds
                }
            }
        }

        return aggregate(days: summaries, appTotals: appTotals)
    }

    public static func hourlyBreakdown(segments: [TimelineSegment], calendar: Calendar = .current) -> [HourlyBucket] {
        var buckets = (0..<24).map { HourlyBucket(hour: $0, activeSeconds: 0, idleSeconds: 0, awaySeconds: 0, duplexSeconds: 0) }
        for seg in segments {
            var cursor = seg.start
            let end = seg.end
            while cursor < end {
                let hour = calendar.component(.hour, from: cursor)
                let startOfHour = calendar.dateInterval(of: .hour, for: cursor)?.start ?? cursor
                let nextHour = calendar.date(byAdding: .hour, value: 1, to: startOfHour) ?? end
                let sliceEnd = min(end, nextHour)
                let dur = max(0, sliceEnd.timeIntervalSince(cursor))
                if (0..<24).contains(hour), dur > 0 {
                    switch seg.presence {
                    case .active: buckets[hour].activeSeconds += dur
                    case .idle: buckets[hour].idleSeconds += dur
                    case .away, .carrying: buckets[hour].awaySeconds += dur
                    }
                    if seg.audioMode == .duplex { buckets[hour].duplexSeconds += dur }
                }
                if sliceEnd <= cursor { break }
                cursor = sliceEnd
            }
        }
        return buckets
    }
}

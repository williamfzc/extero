// Contract tests for TimelineStore persistence, SegmentTracker, merging, and DaySummaryBuilder.
// Uses isolated temporary directories per test case.

import ExteroCore
import Foundation
import XCTest

final class TimelineStoreTests: XCTestCase {
    private func makeTempStore() throws -> TimelineStore {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("extero-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: url)
        }
        return TimelineStore(homeURL: url)
    }

    func testStateAtomicWriteAndReload() throws {
        let store = try makeTempStore()
        let state = DesktopState(
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
            presence: .active,
            audioMode: .micInput,
            posture: .facing,
            place: .deskDocked,
            screenLocked: false,
            idleSeconds: 2.0,
            frontmostApp: "Xcode",
            bundleId: "com.apple.dt.Xcode",
            displayCount: 2,
            onACPower: true,
            micClients: ["com.bytedance.inputmethod.doubaoime"],
            lidAngleDeg: 112.5,
            ambientLight: 118.0,
            imuVibrationRMS: 0.001,
            bleRSSI: -58,
            activeProbes: [.workspace, .input, .audio, .lid, .als, .ble]
        )
        try store.writeState(state)
        let loaded = store.readState()
        XCTAssertEqual(loaded, state)
    }

    func testDateValidationRejectsPathTraversal() throws {
        XCTAssertTrue(TimelineStore.isValidDateString("2026-12-23"))
        XCTAssertFalse(TimelineStore.isValidDateString("../../etc/passwd"))
        XCTAssertFalse(TimelineStore.isValidDateString("2026-13-01"))
        XCTAssertFalse(TimelineStore.isValidDateString("2026-00-10"))
        XCTAssertFalse(TimelineStore.isValidDateString("2026-12-32"))
        XCTAssertFalse(TimelineStore.isValidDateString("2026-1-1"))

        let store = try makeTempStore()
        let evt = StateEvent(timestamp: Date(timeIntervalSince1970: 1_700_000_000), kind: "userLeft")
        XCTAssertThrowsError(try store.append(record: .event(evt), dateString: "../../escape"))
    }

    func testJSONLRoundTripMergingAndSummary() throws {
        let store = try makeTempStore()
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let date = TimelineStore.dateString(for: t0)

        try store.append(segment: TimelineSegment(start: t0, end: t0.addingTimeInterval(600), presence: .active, audioMode: .none, place: .deskDocked, frontmostApp: "Xcode", bundleId: "com.apple.dt.Xcode"))
        // Contiguous active segment — should merge into 1200s
        try store.append(segment: TimelineSegment(start: t0.addingTimeInterval(601), end: t0.addingTimeInterval(1200), presence: .active, audioMode: .none, place: .deskDocked, frontmostApp: "Xcode", bundleId: "com.apple.dt.Xcode"))
        try store.append(segment: TimelineSegment(start: t0.addingTimeInterval(1200), end: t0.addingTimeInterval(1800), presence: .active, audioMode: .duplex, place: .deskDocked, frontmostApp: "Zoom", bundleId: "us.zoom.xos", micClients: ["us.zoom.xos"]))
        try store.append(segment: TimelineSegment(start: t0.addingTimeInterval(1800), end: t0.addingTimeInterval(2100), presence: .idle, audioMode: .micInput, place: .deskDocked, frontmostApp: "Safari", bundleId: "com.apple.Safari", micClients: ["com.bytedance.inputmethod.doubaoime"]))
        // Away segments across display sleep (place change) should merge into a single 300s away segment
        try store.append(segment: TimelineSegment(start: t0.addingTimeInterval(2100), end: t0.addingTimeInterval(2200), presence: .away, audioMode: .none, place: .deskDocked, frontmostApp: "loginwindow"))
        try store.append(segment: TimelineSegment(start: t0.addingTimeInterval(2200), end: t0.addingTimeInterval(2400), presence: .away, audioMode: .none, place: .unknown, frontmostApp: "loginwindow"))
        // Returning from away to a different app must not increment appSwitchCount
        try store.append(segment: TimelineSegment(start: t0.addingTimeInterval(2400), end: t0.addingTimeInterval(2500), presence: .active, audioMode: .none, place: .deskDocked, frontmostApp: "Terminal"))
        try store.append(event: StateEvent(timestamp: t0.addingTimeInterval(1200), kind: "duplexAudioStarted", toPresence: .active, detail: "us.zoom.xos"))
        try store.append(event: StateEvent(timestamp: t0.addingTimeInterval(2100), kind: "userLeft", toPresence: .away))

        let reloaded = TimelineStore(homeURL: store.homeURL)
        let day = reloaded.loadDay(dateString: date)
        XCTAssertEqual(day.segments.count, 5)
        XCTAssertEqual(day.events.count, 2)

        let summary = DaySummaryBuilder.build(date: date, segments: day.segments, events: day.events, activeProbes: [.workspace])
        XCTAssertEqual(summary.activeSeconds, 1900, accuracy: 0.1)
        XCTAssertEqual(summary.idleSeconds, 300, accuracy: 0.1)
        XCTAssertEqual(summary.awaySeconds, 300, accuracy: 0.1)
        XCTAssertEqual(summary.micSeconds, 900, accuracy: 0.1)
        XCTAssertEqual(summary.duplexAudioSeconds, 600, accuracy: 0.1)
        XCTAssertEqual(summary.appSwitchCount, 2)
        XCTAssertEqual(summary.topApps.first?.app, "Xcode")
        XCTAssertEqual(summary.eventCounts["duplexAudioStarted"], 1)
    }

    func testSegmentTrackerCheckpointsAndPreventsSleepStretch() {
        var tracker = SegmentTracker(checkpointSeconds: 30)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let activeState = DesktopState(timestamp: t0, presence: .active, place: .deskDocked, frontmostApp: "Xcode", bundleId: "com.apple.dt.Xcode")

        XCTAssertNil(tracker.update(state: activeState, at: t0, interval: 1))
        XCTAssertNil(tracker.update(state: activeState, at: t0.addingTimeInterval(4), interval: 1))
        XCTAssertNil(tracker.update(state: activeState, at: t0.addingTimeInterval(8), interval: 1))
        XCTAssertNil(tracker.update(state: activeState, at: t0.addingTimeInterval(10), interval: 1))
        // After sleep jump (> maxGap), must NOT stretch across 3600s sleep
        let flushedBeforeSleep = tracker.update(state: activeState, at: t0.addingTimeInterval(3600), interval: 1)
        XCTAssertEqual(flushedBeforeSleep?.durationSeconds ?? -1, 10, accuracy: 0.1)

        // Checkpoint flushes ongoing segment once it reaches >= 30s
        let t1 = t0.addingTimeInterval(3600)
        var checkpoint: TimelineSegment?
        for step in stride(from: 2, through: 32, by: 2) {
            checkpoint = tracker.update(state: activeState, at: t1.addingTimeInterval(Double(step)), interval: 1)
            if checkpoint != nil { break }
        }
        XCTAssertEqual(checkpoint?.durationSeconds ?? -1, 30, accuracy: 0.1)
        XCTAssertEqual(tracker.activeSegment?.start, t1.addingTimeInterval(30))
    }

    func testTopAppsTieBreakingIsDeterministic() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let segs = [
            TimelineSegment(start: t0, end: t0.addingTimeInterval(60), presence: .active, frontmostApp: "Zed"),
            TimelineSegment(start: t0.addingTimeInterval(60), end: t0.addingTimeInterval(120), presence: .active, frontmostApp: "Alpha")
        ]
        let summary = DaySummaryBuilder.build(date: TimelineStore.dateString(for: t0), segments: segs, events: [])
        XCTAssertEqual(summary.topApps.map(\.app), ["Alpha", "Zed"])
    }

    func testListDatesAndRangeSummaryAggregation() throws {
        let store = try makeTempStore()
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let d1 = cal.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 10))!
        let d2 = cal.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 10))!
        try store.append(segment: TimelineSegment(start: d1, end: d1.addingTimeInterval(600), presence: .active, audioMode: .none, frontmostApp: "Xcode"))
        try store.append(segment: TimelineSegment(start: d2, end: d2.addingTimeInterval(300), presence: .active, audioMode: .duplex, frontmostApp: "Zoom"))
        try store.append(segment: TimelineSegment(start: d2.addingTimeInterval(300), end: d2.addingTimeInterval(420), presence: .away, audioMode: .none, frontmostApp: "loginwindow"))
        try store.append(event: StateEvent(timestamp: d2, kind: "duplexAudioStarted", detail: "us.zoom.xos"))

        XCTAssertEqual(store.listDates(), ["2026-12-21", "2026-12-22"])
        let dates = DaySummaryBuilder.datesBetween(start: "2026-12-21", end: "2026-12-23", calendar: cal)
        XCTAssertEqual(dates, ["2026-12-21", "2026-12-22", "2026-12-23"])

        let range = DaySummaryBuilder.buildRange(dates: dates, store: store)
        XCTAssertEqual(range.daysCount, 3)
        XCTAssertEqual(range.trackedDays, 2)
        XCTAssertEqual(range.activeSeconds, 900, accuracy: 0.1)
        XCTAssertEqual(range.duplexAudioSeconds, 300, accuracy: 0.1)
        XCTAssertEqual(range.awaySeconds, 120, accuracy: 0.1)
        XCTAssertEqual(range.topApps.first?.app, "Xcode")
        XCTAssertEqual(range.eventCounts["duplexAudioStarted"], 1)
    }

    func testHourlyBreakdownSplitsCrossHourSegments() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let start = cal.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 14, minute: 30))!
        let end = cal.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 15, minute: 20))!
        let buckets = DaySummaryBuilder.hourlyBreakdown(segments: [
            TimelineSegment(start: start, end: end, presence: .active, audioMode: .duplex, frontmostApp: "飞书")
        ], calendar: cal)
        XCTAssertEqual(buckets.count, 24)
        XCTAssertEqual(buckets[14].activeSeconds, 1800, accuracy: 0.1)
        XCTAssertEqual(buckets[14].duplexSeconds, 1800, accuracy: 0.1)
        XCTAssertEqual(buckets[15].activeSeconds, 1200, accuracy: 0.1)
        XCTAssertEqual(buckets[15].duplexSeconds, 1200, accuracy: 0.1)
        XCTAssertEqual(buckets[13].activeSeconds, 0, accuracy: 0.1)
    }

    func testRangeSummaryPreservesAppsOutsideDailyTop8() throws {
        let store = try makeTempStore()
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let dates = ["2026-12-21", "2026-12-22", "2026-12-23"]

        for (dayIdx, dayNum) in [21, 22, 23].enumerated() {
            var cursor = cal.date(from: DateComponents(year: 2026, month: 12, day: dayNum, hour: 9))!
            // 8 unique apps per day at 100s each -> rank #1..#8 on that day
            for appIdx in 1...8 {
                let end = cursor.addingTimeInterval(100)
                try store.append(segment: TimelineSegment(start: cursor, end: end, presence: .active, frontmostApp: "Day\(dayIdx)-App\(appIdx)"))
                cursor = end
            }
            // SteadyApp is 80s per day -> #9 on every single day, but 240s total -> #1 over the range
            let steadyEnd = cursor.addingTimeInterval(80)
            try store.append(segment: TimelineSegment(start: cursor, end: steadyEnd, presence: .active, frontmostApp: "SteadyApp"))
            cursor = steadyEnd
            // Away segment must still be ignored
            try store.append(segment: TimelineSegment(start: cursor, end: cursor.addingTimeInterval(500), presence: .away, frontmostApp: "loginwindow"))
        }

        let range = DaySummaryBuilder.buildRange(dates: dates, store: store)
        for day in range.days {
            XCTAssertFalse(day.topApps.contains { $0.app == "SteadyApp" })
        }
        XCTAssertEqual(range.topApps.first?.app, "SteadyApp")
        XCTAssertEqual(range.topApps.first?.seconds ?? 0, 240, accuracy: 0.1)
        XCTAssertFalse(range.topApps.contains { $0.app == "loginwindow" })
    }
}

// Contract tests for TimelineStore persistence, contiguous merging, and DaySummaryBuilder aggregation.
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
            presence: .activeDesk,
            activity: .flow,
            posture: .facing,
            place: .deskDocked,
            inMeeting: false,
            confidence: 0.85,
            frontmostApp: "Xcode",
            lidAngleDeg: 112.5,
            bleRSSI: -58,
            activeProbes: [.workspace, .input, .lid, .ble]
        )
        try store.writeState(state)
        let loaded = store.readState()
        XCTAssertEqual(loaded, state)
    }

    func testJSONLRoundTripMergingAndSummary() throws {
        let store = try makeTempStore()
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let date = TimelineStore.dateString(for: t0)

        try store.append(segment: TimelineSegment(start: t0, end: t0.addingTimeInterval(600), presence: .activeDesk, activity: .flow, place: .deskDocked, frontmostApp: "Xcode"))
        // Contiguous flow segment — should merge into 1200s
        try store.append(segment: TimelineSegment(start: t0.addingTimeInterval(601), end: t0.addingTimeInterval(1200), presence: .activeDesk, activity: .flow, place: .deskDocked, frontmostApp: "Xcode"))
        try store.append(segment: TimelineSegment(start: t0.addingTimeInterval(1205), end: t0.addingTimeInterval(1805), presence: .meeting, activity: .idle, place: .deskDocked, frontmostApp: "Zoom", inMeeting: true))
        try store.append(segment: TimelineSegment(start: t0.addingTimeInterval(1810), end: t0.addingTimeInterval(2110), presence: .phoneDistraction, activity: .idle, place: .deskDocked, frontmostApp: "Safari"))
        try store.append(segment: TimelineSegment(start: t0.addingTimeInterval(2115), end: t0.addingTimeInterval(2415), presence: .away, activity: .idle, place: .deskDocked, frontmostApp: "Safari"))
        try store.append(event: StateEvent(timestamp: t0.addingTimeInterval(1205), kind: .meetingStarted, toPresence: .meeting))
        try store.append(event: StateEvent(timestamp: t0.addingTimeInterval(2115), kind: .userLeft, toPresence: .away))

        let reloaded = TimelineStore(homeURL: store.homeURL)
        let day = reloaded.loadDay(dateString: date)
        XCTAssertEqual(day.segments.count, 4)
        XCTAssertEqual(day.events.count, 2)

        let summary = DaySummaryBuilder.build(date: date, segments: day.segments, events: day.events, activeProbes: [.workspace])
        XCTAssertEqual(summary.flowSeconds, 1200, accuracy: 0.1)
        XCTAssertEqual(summary.longestFlowSeconds, 1200, accuracy: 0.1)
        XCTAssertEqual(summary.meetingSeconds, 600, accuracy: 0.1)
        XCTAssertEqual(summary.distractionSeconds, 300, accuracy: 0.1)
        XCTAssertEqual(summary.awaySeconds, 300, accuracy: 0.1)
        XCTAssertEqual(summary.effectiveSeconds, 1800, accuracy: 0.1)
        XCTAssertEqual(summary.appSwitchCount, 2)
        XCTAssertEqual(summary.topApps.first?.app, "Xcode")
        XCTAssertEqual(summary.eventCounts["meetingStarted"], 1)
    }
}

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

    func testJSONLRoundTripMergingAndSummary() throws {
        let store = try makeTempStore()
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let date = TimelineStore.dateString(for: t0)

        try store.append(segment: TimelineSegment(start: t0, end: t0.addingTimeInterval(600), presence: .active, audioMode: .none, place: .deskDocked, frontmostApp: "Xcode", bundleId: "com.apple.dt.Xcode"))
        // Contiguous active segment — should merge into 1200s
        try store.append(segment: TimelineSegment(start: t0.addingTimeInterval(601), end: t0.addingTimeInterval(1200), presence: .active, audioMode: .none, place: .deskDocked, frontmostApp: "Xcode", bundleId: "com.apple.dt.Xcode"))
        try store.append(segment: TimelineSegment(start: t0.addingTimeInterval(1200), end: t0.addingTimeInterval(1800), presence: .active, audioMode: .duplex, place: .deskDocked, frontmostApp: "Zoom", bundleId: "us.zoom.xos", micClients: ["us.zoom.xos"]))
        try store.append(segment: TimelineSegment(start: t0.addingTimeInterval(1800), end: t0.addingTimeInterval(2100), presence: .idle, audioMode: .micInput, place: .deskDocked, frontmostApp: "Safari", bundleId: "com.apple.Safari", micClients: ["com.bytedance.inputmethod.doubaoime"]))
        try store.append(segment: TimelineSegment(start: t0.addingTimeInterval(2100), end: t0.addingTimeInterval(2400), presence: .away, audioMode: .none, place: .deskDocked, frontmostApp: "Safari", bundleId: "com.apple.Safari"))
        try store.append(event: StateEvent(timestamp: t0.addingTimeInterval(1200), kind: .duplexAudioStarted, toPresence: .active, detail: "us.zoom.xos"))
        try store.append(event: StateEvent(timestamp: t0.addingTimeInterval(2100), kind: .userLeft, toPresence: .away))

        let reloaded = TimelineStore(homeURL: store.homeURL)
        let day = reloaded.loadDay(dateString: date)
        XCTAssertEqual(day.segments.count, 4)
        XCTAssertEqual(day.events.count, 2)

        let summary = DaySummaryBuilder.build(date: date, segments: day.segments, events: day.events, activeProbes: [.workspace])
        XCTAssertEqual(summary.activeSeconds, 1800, accuracy: 0.1)
        XCTAssertEqual(summary.idleSeconds, 300, accuracy: 0.1)
        XCTAssertEqual(summary.awaySeconds, 300, accuracy: 0.1)
        XCTAssertEqual(summary.micSeconds, 900, accuracy: 0.1)
        XCTAssertEqual(summary.duplexAudioSeconds, 600, accuracy: 0.1)
        XCTAssertEqual(summary.appSwitchCount, 2)
        XCTAssertEqual(summary.topApps.first?.app, "Xcode")
        XCTAssertEqual(summary.eventCounts["duplexAudioStarted"], 1)
    }
}

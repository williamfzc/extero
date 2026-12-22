// Contract tests for StateFusionEngine: presence, activity, hysteresis, cross-device cues, and confidence.
// Verifies pure domain transitions with zero OS or hardware dependencies.

import ExteroCore
import Foundation
import XCTest

final class StateFusionTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    func testScreenLockTriggersAwayImmediately() {
        var engine = StateFusionEngine(debounceTicks: 3)
        let (s1, e1) = engine.process(SignalSample(timestamp: t0, frontmostApp: "Xcode", idleSeconds: 1))
        XCTAssertEqual(s1.presence, .activeDesk)
        XCTAssertTrue(e1.isEmpty)

        let (s2, e2) = engine.process(SignalSample(timestamp: t0.addingTimeInterval(1), screenLocked: true, idleSeconds: 2))
        XCTAssertEqual(s2.presence, .away)
        XCTAssertEqual(e2.map(\.kind), [.userLeft])

        // Debounced return
        _ = engine.process(SignalSample(timestamp: t0.addingTimeInterval(2), idleSeconds: 0))
        _ = engine.process(SignalSample(timestamp: t0.addingTimeInterval(3), idleSeconds: 0))
        let (s5, e5) = engine.process(SignalSample(timestamp: t0.addingTimeInterval(4), idleSeconds: 0))
        XCTAssertEqual(s5.presence, .activeDesk)
        XCTAssertEqual(e5.map(\.kind), [.userReturned])
    }

    func testLidCloseTriggersAwayImmediately() {
        var engine = StateFusionEngine(debounceTicks: 3)
        _ = engine.process(SignalSample(timestamp: t0, idleSeconds: 0, lidAngleDeg: 110))
        let (s2, e2) = engine.process(SignalSample(timestamp: t0.addingTimeInterval(1), idleSeconds: 0, lidAngleDeg: 15))
        XCTAssertEqual(s2.presence, .away)
        XCTAssertEqual(e2.map(\.kind), [.userLeft])
    }

    func testMeetingStartedAndEndedViaMicInUse() {
        var engine = StateFusionEngine(debounceTicks: 2)
        _ = engine.process(SignalSample(timestamp: t0, idleSeconds: 0, micInUse: false))
        let (s2, e2) = engine.process(SignalSample(timestamp: t0.addingTimeInterval(1), idleSeconds: 30, micInUse: true))
        XCTAssertEqual(s2.presence, .meeting)
        XCTAssertTrue(s2.inMeeting)
        XCTAssertEqual(e2.map(\.kind), [.meetingStarted])

        _ = engine.process(SignalSample(timestamp: t0.addingTimeInterval(2), idleSeconds: 0, micInUse: false))
        let (s4, e4) = engine.process(SignalSample(timestamp: t0.addingTimeInterval(3), idleSeconds: 0, micInUse: false))
        XCTAssertEqual(s4.presence, .activeDesk)
        XCTAssertEqual(e4.map(\.kind), [.meetingEnded])
    }

    func testAirpodsPostureCrossDeviceStates() {
        var engine = StateFusionEngine(debounceTicks: 2)
        _ = engine.process(SignalSample(timestamp: t0, idleSeconds: 0, airpodsPosture: .facing))

        // Looking down while idle -> phoneDistraction
        _ = engine.process(SignalSample(timestamp: t0.addingTimeInterval(1), idleSeconds: 25, airpodsPosture: .lookingDown))
        let (phone, phoneEvents) = engine.process(SignalSample(timestamp: t0.addingTimeInterval(2), idleSeconds: 26, airpodsPosture: .lookingDown))
        XCTAssertEqual(phone.presence, .phoneDistraction)
        XCTAssertEqual(phoneEvents.map(\.kind), [.phoneDistraction])

        // Turned away while idle -> talkingNearby
        _ = engine.process(SignalSample(timestamp: t0.addingTimeInterval(3), idleSeconds: 25, airpodsPosture: .turnedAway))
        let (talking, _) = engine.process(SignalSample(timestamp: t0.addingTimeInterval(4), idleSeconds: 26, airpodsPosture: .turnedAway))
        XCTAssertEqual(talking.presence, .talkingNearby)

        // Leaning back while idle -> resting
        _ = engine.process(SignalSample(timestamp: t0.addingTimeInterval(5), idleSeconds: 25, airpodsPosture: .leaningBack))
        let (resting, _) = engine.process(SignalSample(timestamp: t0.addingTimeInterval(6), idleSeconds: 26, airpodsPosture: .leaningBack))
        XCTAssertEqual(resting.presence, .resting)
    }

    func testBLEAwayAndCarryingTransitions() {
        var engine = StateFusionEngine(bleAwayRSSIThreshold: -80, debounceTicks: 2)
        _ = engine.process(SignalSample(timestamp: t0, idleSeconds: 0, bleRSSI: -55))

        _ = engine.process(SignalSample(timestamp: t0.addingTimeInterval(1), idleSeconds: 20, bleRSSI: -88))
        let (awayState, awayEvents) = engine.process(SignalSample(timestamp: t0.addingTimeInterval(2), idleSeconds: 21, bleRSSI: -90))
        XCTAssertEqual(awayState.presence, .away)
        XCTAssertEqual(awayEvents.map(\.kind), [.userLeft])

        _ = engine.process(SignalSample(timestamp: t0.addingTimeInterval(3), idleSeconds: 22, imuCarrying: true))
        let (carrying, carryEvents) = engine.process(SignalSample(timestamp: t0.addingTimeInterval(4), idleSeconds: 23, imuCarrying: true))
        XCTAssertEqual(carrying.presence, .carrying)
        XCTAssertEqual(carryEvents.map(\.kind), [.carryingStarted])
    }

    func testFlowAndStrugglingActivityStates() {
        var engine = StateFusionEngine(flowThresholdSeconds: 10, debounceTicks: 1)
        let (s0, _) = engine.process(SignalSample(timestamp: t0, frontmostApp: "Xcode", idleSeconds: 0, backspaceRatio: 0.05, appSwitchesPerMin: 1))
        XCTAssertEqual(s0.activity, .steady)

        let (s1, e1) = engine.process(SignalSample(timestamp: t0.addingTimeInterval(11), frontmostApp: "Xcode", idleSeconds: 0, backspaceRatio: 0.05, appSwitchesPerMin: 1))
        XCTAssertEqual(s1.activity, .flow)
        XCTAssertEqual(e1.map(\.kind), [.flowStarted])

        let (s2, e2) = engine.process(SignalSample(timestamp: t0.addingTimeInterval(12), frontmostApp: "Xcode", idleSeconds: 0, backspaceRatio: 0.35, appSwitchesPerMin: 2))
        XCTAssertEqual(s2.activity, .struggling)
        XCTAssertEqual(e2.map(\.kind), [.flowEnded])
    }

    func testGracefulDegradationConfidenceMath() {
        var engine = StateFusionEngine()
        let baseOnly = SignalSample(timestamp: t0, probeHealths: [
            ProbeHealth(kind: .workspace, status: .active),
            ProbeHealth(kind: .input, status: .active),
            ProbeHealth(kind: .airpods, status: .unavailable)
        ])
        XCTAssertEqual(engine.process(baseOnly).0.confidence, 0.45, accuracy: 0.001)

        let full = SignalSample(timestamp: t0.addingTimeInterval(1), probeHealths: [
            ProbeHealth(kind: .workspace, status: .active),
            ProbeHealth(kind: .input, status: .active),
            ProbeHealth(kind: .audio, status: .active),
            ProbeHealth(kind: .lid, status: .active),
            ProbeHealth(kind: .airpods, status: .active),
            ProbeHealth(kind: .ble, status: .active)
        ])
        XCTAssertEqual(engine.process(full).0.confidence, 1.0, accuracy: 0.001)
    }
}

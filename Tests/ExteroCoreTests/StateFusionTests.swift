// Contract tests for StateFusionEngine: factual presence, audioMode, hysteresis, and raw evidence.
// Verifies pure domain transitions with zero OS or hardware dependencies.

import ExteroCore
import Foundation
import XCTest

final class StateFusionTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    func testScreenLockAndLoginWindowTriggerAwayImmediately() {
        var engine = StateFusionEngine(debounceTicks: 3)
        let (s1, e1) = engine.process(SignalSample(timestamp: t0, frontmostApp: "Xcode", idleSeconds: 1))
        XCTAssertEqual(s1.presence, .active)
        XCTAssertTrue(e1.isEmpty)

        let (s2, e2) = engine.process(SignalSample(timestamp: t0.addingTimeInterval(1), screenLocked: true, idleSeconds: 2))
        XCTAssertEqual(s2.presence, .away)
        XCTAssertTrue(s2.screenLocked)
        XCTAssertEqual(e2.map(\.kind), [.userLeft])

        // Debounced return
        _ = engine.process(SignalSample(timestamp: t0.addingTimeInterval(2), idleSeconds: 0))
        _ = engine.process(SignalSample(timestamp: t0.addingTimeInterval(3), idleSeconds: 0))
        let (s5, e5) = engine.process(SignalSample(timestamp: t0.addingTimeInterval(4), idleSeconds: 0))
        XCTAssertEqual(s5.presence, .active)
        XCTAssertEqual(e5.map(\.kind), [.userReturned])

        // loginwindow triggers away immediately even when screenLocked is false
        let (s6, e6) = engine.process(SignalSample(
            timestamp: t0.addingTimeInterval(5),
            frontmostApp: "loginwindow",
            bundleId: "com.apple.loginwindow",
            screenLocked: false,
            idleSeconds: 1
        ))
        XCTAssertEqual(s6.presence, .away)
        XCTAssertTrue(s6.screenLocked)
        XCTAssertEqual(e6.map(\.kind), [.userLeft])
    }

    func testLidCloseTriggersAwayImmediately() {
        var engine = StateFusionEngine(debounceTicks: 3)
        _ = engine.process(SignalSample(timestamp: t0, idleSeconds: 0, lidAngleDeg: 110))
        let (s2, e2) = engine.process(SignalSample(timestamp: t0.addingTimeInterval(1), idleSeconds: 0, lidAngleDeg: 15))
        XCTAssertEqual(s2.presence, .away)
        XCTAssertEqual(e2.map(\.kind), [.userLeft])
    }

    func testStationaryIdleTransitionsToIdleThenAway() {
        var engine = StateFusionEngine(debounceTicks: 2)
        let (s0, _) = engine.process(SignalSample(timestamp: t0, idleSeconds: 5, imuVibrationRMS: 0.001))
        XCTAssertEqual(s0.presence, .active)

        _ = engine.process(SignalSample(timestamp: t0.addingTimeInterval(1), idleSeconds: 30, imuVibrationRMS: 0.001))
        let (s2, e2) = engine.process(SignalSample(timestamp: t0.addingTimeInterval(2), idleSeconds: 31, imuVibrationRMS: 0.001))
        XCTAssertEqual(s2.presence, .idle)
        XCTAssertTrue(e2.isEmpty)

        // Vibration >= 0.015 keeps state at .idle even when idleSeconds >= 120
        _ = engine.process(SignalSample(timestamp: t0.addingTimeInterval(3), idleSeconds: 130, imuVibrationRMS: 0.02))
        let (vib, vibEvents) = engine.process(SignalSample(timestamp: t0.addingTimeInterval(4), idleSeconds: 131, imuVibrationRMS: 0.02))
        XCTAssertEqual(vib.presence, .idle)
        XCTAssertTrue(vibEvents.isEmpty)

        // Stationary desk with idleSeconds >= 120 transitions to .away
        _ = engine.process(SignalSample(timestamp: t0.addingTimeInterval(5), idleSeconds: 132, imuVibrationRMS: 0.001))
        let (away, awayEvents) = engine.process(SignalSample(timestamp: t0.addingTimeInterval(6), idleSeconds: 133, imuVibrationRMS: 0.001))
        XCTAssertEqual(away.presence, .away)
        XCTAssertEqual(awayEvents.map(\.kind), [.userLeft])
    }

    func testVoiceInputMicOnlyDoesNotEmitDuplex() {
        var engine = StateFusionEngine(debounceTicks: 2)
        _ = engine.process(SignalSample(timestamp: t0, idleSeconds: 0))

        // First tick is debounced
        let (tick1, e1) = engine.process(SignalSample(
            timestamp: t0.addingTimeInterval(1),
            idleSeconds: 0,
            micInUse: true,
            audioPlaying: false,
            micClients: ["com.bytedance.inputmethod.doubaoime"]
        ))
        XCTAssertEqual(tick1.audioMode, .none)
        XCTAssertTrue(e1.isEmpty)

        let (tick2, e2) = engine.process(SignalSample(
            timestamp: t0.addingTimeInterval(2),
            idleSeconds: 0,
            micInUse: true,
            audioPlaying: false,
            micClients: ["com.bytedance.inputmethod.doubaoime"]
        ))
        XCTAssertEqual(tick2.audioMode, .micInput)
        XCTAssertEqual(tick2.micClients, ["com.bytedance.inputmethod.doubaoime"])
        XCTAssertEqual(e2.map(\.kind), [.micStarted])
        XCTAssertEqual(e2.first?.detail, "com.bytedance.inputmethod.doubaoime")
    }

    func testDuplexAudioDebouncedStartAndEnd() {
        var engine = StateFusionEngine(debounceTicks: 2)
        _ = engine.process(SignalSample(timestamp: t0, idleSeconds: 0))

        let (blip, blipEvents) = engine.process(SignalSample(
            timestamp: t0.addingTimeInterval(1),
            idleSeconds: 5,
            micInUse: true,
            audioPlaying: true,
            micClients: ["com.electron.lark"],
            audioOutputClients: ["com.electron.lark"]
        ))
        XCTAssertEqual(blip.audioMode, .none)
        XCTAssertTrue(blipEvents.isEmpty)

        let (on, onEvents) = engine.process(SignalSample(
            timestamp: t0.addingTimeInterval(2),
            idleSeconds: 6,
            micInUse: true,
            audioPlaying: true,
            micClients: ["com.electron.lark"],
            audioOutputClients: ["com.electron.lark"]
        ))
        XCTAssertEqual(on.audioMode, .duplex)
        XCTAssertEqual(onEvents.map(\.kind), [.micStarted, .duplexAudioStarted])
        XCTAssertEqual(onEvents.first?.detail, "com.electron.lark")

        _ = engine.process(SignalSample(timestamp: t0.addingTimeInterval(3), idleSeconds: 0))
        let (off, offEvents) = engine.process(SignalSample(timestamp: t0.addingTimeInterval(4), idleSeconds: 0))
        XCTAssertEqual(off.audioMode, .none)
        XCTAssertEqual(offEvents.map(\.kind), [.micEnded, .duplexAudioEnded])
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

    func testDesktopStatePreservesObservationEvidence() {
        var engine = StateFusionEngine()
        let sample = SignalSample(
            timestamp: t0,
            frontmostApp: "Cursor",
            bundleId: "com.todesktop.cursor",
            windowTitle: "Models.swift",
            displayCount: 2,
            externalDisplay: true,
            onACPower: true,
            idleSeconds: 3.5,
            keystrokesPerMin: 42,
            backspaceRatio: 0.08,
            appSwitchesPerMin: 1,
            micClients: ["b.client", "a.client"],
            audioOutputClients: ["com.spotify.client"],
            imuVibrationRMS: 0.0012,
            lidAngleDeg: 127.0,
            ambientLight: 117.5,
            bleRSSI: -62,
            probeHealths: [
                ProbeHealth(kind: .workspace, status: .active),
                ProbeHealth(kind: .input, status: .active),
                ProbeHealth(kind: .als, status: .active, detail: "117.5 lux"),
                ProbeHealth(kind: .airpods, status: .idle)
            ]
        )
        let (state, _) = engine.process(sample)
        XCTAssertEqual(state.idleSeconds, 3.5)
        XCTAssertEqual(state.frontmostApp, "Cursor")
        XCTAssertEqual(state.bundleId, "com.todesktop.cursor")
        XCTAssertEqual(state.windowTitle, "Models.swift")
        XCTAssertEqual(state.displayCount, 2)
        XCTAssertEqual(state.place, .deskDocked)
        XCTAssertTrue(state.onACPower)
        XCTAssertEqual(state.micClients, ["a.client", "b.client"])
        XCTAssertEqual(state.audioOutputClients, ["com.spotify.client"])
        XCTAssertEqual(state.keystrokesPerMin, 42)
        XCTAssertEqual(state.backspaceRatio, 0.08)
        XCTAssertEqual(state.appSwitchesPerMin, 1)
        XCTAssertEqual(state.imuVibrationRMS, 0.0012)
        XCTAssertEqual(state.lidAngleDeg, 127.0)
        XCTAssertEqual(state.ambientLight, 117.5)
        XCTAssertEqual(state.bleRSSI, -62)
        XCTAssertEqual(state.activeProbes, [.workspace, .input, .als])
    }
}

// Contract tests for StateFusionEngine: factual presence, audioMode, hysteresis, and raw evidence.
// Verifies pure DesktopState fusion with zero OS, hardware, or hardcoded event dependencies.

import ExteroCore
import Foundation
import XCTest

final class StateFusionTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    func testScreenLockAndLoginWindowTriggerAwayImmediately() {
        var engine = StateFusionEngine(debounceTicks: 3)
        let s1 = engine.process(SignalSample(timestamp: t0, frontmostApp: "Xcode", idleSeconds: 1))
        XCTAssertEqual(s1.presence, .active)

        let s2 = engine.process(SignalSample(timestamp: t0.addingTimeInterval(1), screenLocked: true, idleSeconds: 2))
        XCTAssertEqual(s2.presence, .away)
        XCTAssertTrue(s2.screenLocked)

        // Explicit unlock with active input returns immediately
        let s3 = engine.process(SignalSample(timestamp: t0.addingTimeInterval(2), screenLocked: false, idleSeconds: 0))
        XCTAssertEqual(s3.presence, .active)

        // loginwindow triggers away immediately even when screenLocked is false
        let s4 = engine.process(SignalSample(
            timestamp: t0.addingTimeInterval(3),
            frontmostApp: "loginwindow",
            bundleId: "com.apple.loginwindow",
            screenLocked: false,
            idleSeconds: 1
        ))
        XCTAssertEqual(s4.presence, .away)
        XCTAssertTrue(s4.screenLocked)
    }

    func testLidCloseTriggersAwayImmediatelyAndCarryingSpikeIsDebounced() {
        var engine = StateFusionEngine(debounceTicks: 3)
        _ = engine.process(SignalSample(timestamp: t0, idleSeconds: 0, lidAngleDeg: 110))
        let s2 = engine.process(SignalSample(timestamp: t0.addingTimeInterval(1), idleSeconds: 0, lidAngleDeg: 15))
        XCTAssertEqual(s2.presence, .away)

        // A single-tick IMU carrying spike while lid is closed must not bypass debounce
        let spike = engine.process(SignalSample(timestamp: t0.addingTimeInterval(2), idleSeconds: 1, imuCarrying: true, lidAngleDeg: 0))
        XCTAssertEqual(spike.presence, .away)
    }

    func testStationaryIdleTransitionsToIdleThenAway() {
        var engine = StateFusionEngine(debounceTicks: 2)
        let s0 = engine.process(SignalSample(timestamp: t0, idleSeconds: 5, imuVibrationRMS: 0.001))
        XCTAssertEqual(s0.presence, .active)

        _ = engine.process(SignalSample(timestamp: t0.addingTimeInterval(1), idleSeconds: 30, imuVibrationRMS: 0.001))
        let s2 = engine.process(SignalSample(timestamp: t0.addingTimeInterval(2), idleSeconds: 31, imuVibrationRMS: 0.001))
        XCTAssertEqual(s2.presence, .idle)

        // Vibration >= 0.015 keeps state at .idle even when idleSeconds >= 120
        _ = engine.process(SignalSample(timestamp: t0.addingTimeInterval(3), idleSeconds: 130, imuVibrationRMS: 0.02))
        let vib = engine.process(SignalSample(timestamp: t0.addingTimeInterval(4), idleSeconds: 131, imuVibrationRMS: 0.02))
        XCTAssertEqual(vib.presence, .idle)

        // Stationary desk with idleSeconds >= 120 transitions to .away
        _ = engine.process(SignalSample(timestamp: t0.addingTimeInterval(5), idleSeconds: 132, imuVibrationRMS: 0.001))
        let away = engine.process(SignalSample(timestamp: t0.addingTimeInterval(6), idleSeconds: 133, imuVibrationRMS: 0.001))
        XCTAssertEqual(away.presence, .away)
    }

    func testVoiceInputDuringIdleStaysActiveAndMicClientsAreLatched() {
        var engine = StateFusionEngine(debounceTicks: 2)
        _ = engine.process(SignalSample(timestamp: t0, idleSeconds: 30))

        // First tick debounces both audioMode and micClients (no contradiction)
        let tick1 = engine.process(SignalSample(
            timestamp: t0.addingTimeInterval(1),
            idleSeconds: 31,
            micInUse: true,
            audioPlaying: false,
            micClients: ["com.bytedance.inputmethod.doubaoime"]
        ))
        XCTAssertEqual(tick1.audioMode, .none)
        XCTAssertTrue(tick1.micClients.isEmpty)

        let tick2 = engine.process(SignalSample(
            timestamp: t0.addingTimeInterval(2),
            idleSeconds: 32,
            micInUse: true,
            audioPlaying: false,
            micClients: ["com.bytedance.inputmethod.doubaoime"]
        ))
        XCTAssertEqual(tick2.presence, .active)
        XCTAssertEqual(tick2.audioMode, .micInput)
        XCTAssertEqual(tick2.micClients, ["com.bytedance.inputmethod.doubaoime"])

        // First ramp-down tick preserves committed micClients until audioMode transitions
        let down1 = engine.process(SignalSample(
            timestamp: t0.addingTimeInterval(3),
            idleSeconds: 33,
            micInUse: false,
            audioPlaying: false,
            micClients: []
        ))
        XCTAssertEqual(down1.audioMode, .micInput)
        XCTAssertEqual(down1.micClients, ["com.bytedance.inputmethod.doubaoime"])

        let down2 = engine.process(SignalSample(
            timestamp: t0.addingTimeInterval(4),
            idleSeconds: 34,
            micInUse: false,
            audioPlaying: false,
            micClients: []
        ))
        XCTAssertEqual(down2.audioMode, .none)
        XCTAssertTrue(down2.micClients.isEmpty)
    }

    func testDuplexAudioDebouncedStartAndEnd() {
        var engine = StateFusionEngine(debounceTicks: 2)
        _ = engine.process(SignalSample(timestamp: t0, idleSeconds: 0))

        let blip = engine.process(SignalSample(
            timestamp: t0.addingTimeInterval(1),
            idleSeconds: 5,
            micInUse: true,
            audioPlaying: true,
            micClients: ["com.electron.lark"],
            audioOutputClients: ["com.electron.lark"]
        ))
        XCTAssertEqual(blip.audioMode, .none)

        let on = engine.process(SignalSample(
            timestamp: t0.addingTimeInterval(2),
            idleSeconds: 6,
            micInUse: true,
            audioPlaying: true,
            micClients: ["com.electron.lark"],
            audioOutputClients: ["com.electron.lark"]
        ))
        XCTAssertEqual(on.audioMode, .duplex)
        XCTAssertEqual(on.micClients, ["com.electron.lark"])

        _ = engine.process(SignalSample(timestamp: t0.addingTimeInterval(3), idleSeconds: 0))
        let off = engine.process(SignalSample(timestamp: t0.addingTimeInterval(4), idleSeconds: 0))
        XCTAssertEqual(off.audioMode, .none)
        XCTAssertTrue(off.micClients.isEmpty)
    }

    func testBLEAwayOutOfRangeStaysAwayAndCarryingTransitions() {
        var engine = StateFusionEngine(bleAwayRSSIThreshold: -80, debounceTicks: 2)
        _ = engine.process(SignalSample(timestamp: t0, idleSeconds: 0, bleRSSI: -55))

        _ = engine.process(SignalSample(timestamp: t0.addingTimeInterval(1), idleSeconds: 20, bleRSSI: -88))
        let awayState = engine.process(SignalSample(timestamp: t0.addingTimeInterval(2), idleSeconds: 21, bleRSSI: -90))
        XCTAssertEqual(awayState.presence, .away)

        // Phone goes out of range (rssi == nil) — must stay .away
        let outOfRangeHealth = [ProbeHealth(kind: .ble, status: .idle, detail: "Target out of range")]
        _ = engine.process(SignalSample(timestamp: t0.addingTimeInterval(20), idleSeconds: 40, bleRSSI: nil, probeHealths: outOfRangeHealth))
        let stillAway = engine.process(SignalSample(timestamp: t0.addingTimeInterval(21), idleSeconds: 41, bleRSSI: nil, probeHealths: outOfRangeHealth))
        XCTAssertEqual(stillAway.presence, .away)

        _ = engine.process(SignalSample(timestamp: t0.addingTimeInterval(22), idleSeconds: 42, imuCarrying: true))
        let carrying = engine.process(SignalSample(timestamp: t0.addingTimeInterval(23), idleSeconds: 43, imuCarrying: true))
        XCTAssertEqual(carrying.presence, .carrying)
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
            audioPlaying: true,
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
        let state = engine.process(sample)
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

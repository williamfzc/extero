// Deterministic fusion engine converting SignalSample streams into factual DesktopState and StateEvents.
// Pure Swift domain logic emitting only verifiable physical/system transitions with hysteresis.

import Foundation

public struct StateFusionEngine: Sendable {
    public var bleAwayRSSIThreshold: Int
    public var debounceTicks: Int

    private var currentPresence: PresenceState = .active
    private var pendingPresence: PresenceState?
    private var pendingPresenceTicks: Int = 0
    private var currentAudioMode: AudioMode = .none
    private var pendingAudioMode: AudioMode?
    private var pendingAudioTicks: Int = 0
    private var committedMicClients: [String] = []
    private var committedOutputClients: [String] = []
    private var previousLocked: Bool = false
    private var bleAwayLatched: Bool = false
    private var emittedMicEvent: Bool = false
    private var hasProcessedSample: Bool = false

    public init(bleAwayRSSIThreshold: Int = -80, debounceTicks: Int = 3) {
        self.bleAwayRSSIThreshold = bleAwayRSSIThreshold
        self.debounceTicks = max(1, debounceTicks)
    }

    public mutating func process(_ sample: SignalSample) -> (DesktopState, [StateEvent]) {
        let locked = isLockedOrLoginWindow(sample)
        let hasMic = sample.micInUse || !sample.micClients.isEmpty
        let hasOut = sample.audioPlaying || !sample.audioOutputClients.isEmpty
        let sortedMicClients = sample.micClients.sorted()
        let sortedOutputClients = sample.audioOutputClients.sorted()

        updateBLELatch(sample, hasMic: hasMic)
        let rawPresence = inferPresence(sample, locked: locked, hasMic: hasMic, hasOut: hasOut)
        let rawAudioMode = inferAudioMode(hasMic: hasMic, hasOut: hasOut)
        let lidClosed = sample.lidAngleDeg.map { $0 < 25 } ?? false
        let isStrongInstant = (rawPresence == .away && (locked || lidClosed))
            || (previousLocked && !locked && rawPresence == .active)
        let micDetail = sortedMicClients.isEmpty ? nil : sortedMicClients.joined(separator: ",")

        var events: [StateEvent] = []
        let previousPresence = currentPresence

        if !hasProcessedSample {
            hasProcessedSample = true
            currentPresence = rawPresence
            pendingPresence = nil
            pendingPresenceTicks = 0
            currentAudioMode = rawAudioMode
            pendingAudioMode = nil
            pendingAudioTicks = 0
            syncCommittedAudioClients(rawMic: sortedMicClients, rawOut: sortedOutputClients)
            if rawAudioMode == .duplex {
                emittedMicEvent = false
                events.append(StateEvent(timestamp: sample.timestamp, kind: .duplexAudioStarted, toPresence: currentPresence, detail: micDetail))
            } else if rawAudioMode == .micInput && Self.shouldEmitMicEvent(clients: sortedMicClients) {
                emittedMicEvent = true
                events.append(StateEvent(timestamp: sample.timestamp, kind: .micStarted, toPresence: currentPresence, detail: micDetail))
            }
        } else {
            if rawPresence != currentPresence {
                if isStrongInstant {
                    commitPresence(rawPresence, from: previousPresence, at: sample.timestamp, events: &events)
                } else if pendingPresence == rawPresence {
                    pendingPresenceTicks += 1
                    if pendingPresenceTicks >= debounceTicks {
                        commitPresence(rawPresence, from: previousPresence, at: sample.timestamp, events: &events)
                    }
                } else {
                    pendingPresence = rawPresence
                    pendingPresenceTicks = 1
                }
            } else {
                pendingPresence = nil
                pendingPresenceTicks = 0
            }

            if rawAudioMode != currentAudioMode {
                if pendingAudioMode == rawAudioMode {
                    pendingAudioTicks += 1
                    if pendingAudioTicks >= debounceTicks {
                        commitAudioMode(rawAudioMode, at: sample.timestamp, micDetail: micDetail, events: &events)
                    }
                } else {
                    pendingAudioMode = rawAudioMode
                    pendingAudioTicks = 1
                }
            } else {
                pendingAudioMode = nil
                pendingAudioTicks = 0
            }
            syncCommittedAudioClients(rawMic: sortedMicClients, rawOut: sortedOutputClients)
        }

        previousLocked = locked

        let state = DesktopState(
            timestamp: sample.timestamp,
            presence: currentPresence,
            audioMode: currentAudioMode,
            posture: sample.airpodsPosture ?? .unknown,
            place: inferPlace(sample),
            screenLocked: locked,
            idleSeconds: sample.idleSeconds,
            frontmostApp: sample.frontmostApp,
            bundleId: sample.bundleId,
            windowTitle: sample.windowTitle,
            displayCount: sample.displayCount,
            onACPower: sample.onACPower,
            micClients: committedMicClients,
            audioOutputClients: committedOutputClients,
            keystrokesPerMin: sample.keystrokesPerMin,
            backspaceRatio: sample.backspaceRatio,
            appSwitchesPerMin: sample.appSwitchesPerMin,
            lidAngleDeg: sample.lidAngleDeg,
            ambientLight: sample.ambientLight,
            imuVibrationRMS: sample.imuVibrationRMS,
            bleRSSI: sample.bleRSSI,
            activeProbes: activeProbeKinds(sample),
            probeHealths: sample.probeHealths
        )
        return (state, events)
    }

    private mutating func updateBLELatch(_ sample: SignalSample, hasMic: Bool) {
        if let rssi = sample.bleRSSI {
            bleAwayLatched = rssi <= bleAwayRSSIThreshold
        } else if sample.probeHealths.contains(where: { $0.kind == .ble && $0.detail == "Target out of range" }) {
            // Keep existing bleAwayLatched without latching from unrelated lock/idle away states
        }
        if sample.idleSeconds < 15 || hasMic {
            bleAwayLatched = false
        }
    }

    private mutating func syncCommittedAudioClients(rawMic: [String], rawOut: [String]) {
        let rampingDownMic = pendingAudioMode == AudioMode.none || pendingAudioMode == AudioMode.playback
        let rampingDownOut = pendingAudioMode == AudioMode.none || pendingAudioMode == AudioMode.micInput
        if currentAudioMode == .micInput || currentAudioMode == .duplex {
            if !rawMic.isEmpty || !rampingDownMic { committedMicClients = rawMic }
        } else {
            committedMicClients = []
        }
        if currentAudioMode == .playback || currentAudioMode == .duplex {
            if !rawOut.isEmpty || !rampingDownOut { committedOutputClients = rawOut }
        } else {
            committedOutputClients = []
        }
    }

    private mutating func commitPresence(
        _ next: PresenceState,
        from previous: PresenceState,
        at timestamp: Date,
        events: inout [StateEvent]
    ) {
        currentPresence = next
        pendingPresence = nil
        pendingPresenceTicks = 0

        if (next == .away || next == .carrying) && previous != .away && previous != .carrying {
            events.append(StateEvent(timestamp: timestamp, kind: .userLeft, fromPresence: previous, toPresence: next))
        }
        if (previous == .away || previous == .carrying) && next != .away && next != .carrying {
            events.append(StateEvent(timestamp: timestamp, kind: .userReturned, fromPresence: previous, toPresence: next))
        }
        if next == .carrying && previous != .carrying {
            events.append(StateEvent(timestamp: timestamp, kind: .carryingStarted, fromPresence: previous, toPresence: next))
        }
    }

    private mutating func commitAudioMode(
        _ next: AudioMode,
        at timestamp: Date,
        micDetail: String?,
        events: inout [StateEvent]
    ) {
        let prev = currentAudioMode
        currentAudioMode = next
        pendingAudioMode = nil
        pendingAudioTicks = 0

        let rawClients = micDetail.map { $0.split(separator: ",").map(String.init) } ?? []
        if prev != .duplex && next == .duplex {
            emittedMicEvent = false
            events.append(StateEvent(timestamp: timestamp, kind: .duplexAudioStarted, toPresence: currentPresence, detail: micDetail))
            return
        }
        if prev == .duplex && next != .duplex {
            events.append(StateEvent(timestamp: timestamp, kind: .duplexAudioEnded, toPresence: currentPresence))
            if next == .micInput && Self.shouldEmitMicEvent(clients: rawClients) {
                emittedMicEvent = true
                events.append(StateEvent(timestamp: timestamp, kind: .micStarted, toPresence: currentPresence, detail: micDetail))
            }
            return
        }
        if prev != .micInput && next == .micInput && Self.shouldEmitMicEvent(clients: rawClients) {
            emittedMicEvent = true
            events.append(StateEvent(timestamp: timestamp, kind: .micStarted, toPresence: currentPresence, detail: micDetail))
        } else if prev == .micInput && next != .micInput && emittedMicEvent {
            emittedMicEvent = false
            events.append(StateEvent(timestamp: timestamp, kind: .micEnded, toPresence: currentPresence))
        }
    }

    private static func isInputMethodClient(_ bundleId: String) -> Bool {
        let lower = bundleId.lowercased()
        return lower.contains("inputmethod") || lower.contains("dictation")
    }

    private static func shouldEmitMicEvent(clients: [String]) -> Bool {
        clients.isEmpty || clients.contains { !isInputMethodClient($0) }
    }

    private func isLockedOrLoginWindow(_ sample: SignalSample) -> Bool {
        sample.screenLocked || sample.bundleId == "com.apple.loginwindow" || sample.frontmostApp == "loginwindow"
    }

    private func inferPresence(_ sample: SignalSample, locked: Bool, hasMic: Bool, hasOut: Bool) -> PresenceState {
        if sample.imuCarrying == true { return .carrying }
        if locked { return .away }
        if let lid = sample.lidAngleDeg, lid < 25 { return .away }
        if bleAwayLatched && sample.idleSeconds >= 15 && !hasMic { return .away }
        let vib = sample.imuVibrationRMS ?? 0
        if sample.idleSeconds >= 120 && !hasMic && !hasOut && vib < 0.015 {
            return .away
        }
        if sample.idleSeconds < 15 || hasMic { return .active }
        return .idle
    }

    private func inferAudioMode(hasMic: Bool, hasOut: Bool) -> AudioMode {
        if hasMic && hasOut { return .duplex }
        if hasMic { return .micInput }
        if hasOut { return .playback }
        return .none
    }

    private func inferPlace(_ sample: SignalSample) -> PlaceKind {
        if sample.screenMirroring { return .presenting }
        if sample.externalDisplay { return .deskDocked }
        if !sample.onACPower && sample.displayCount == 1 { return .mobile }
        return .unknown
    }

    private func activeProbeKinds(_ sample: SignalSample) -> [ProbeKind] {
        if !sample.probeHealths.isEmpty {
            return sample.probeHealths.filter { $0.status == .active }.map(\.kind)
        }
        var kinds: [ProbeKind] = [.workspace, .input]
        if sample.micInUse || sample.audioPlaying || sample.airpodsConnected || !sample.micClients.isEmpty || !sample.audioOutputClients.isEmpty {
            kinds.append(.audio)
        }
        if sample.imuVibrationRMS != nil || sample.imuCarrying != nil { kinds.append(.imu) }
        if sample.lidAngleDeg != nil { kinds.append(.lid) }
        if sample.ambientLight != nil { kinds.append(.als) }
        if sample.airpodsPosture != nil { kinds.append(.airpods) }
        if sample.bleRSSI != nil { kinds.append(.ble) }
        return kinds
    }
}

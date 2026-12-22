// Deterministic state fusion engine converting SignalSample streams into DesktopState and StateEvents.
// Pure Swift domain logic with hysteresis, AirPods/BLE cross-device rules, and graceful degradation.

import Foundation

public struct StateFusionEngine: Sendable {
    public var bleAwayRSSIThreshold: Int
    public var flowThresholdSeconds: Double
    public var debounceTicks: Int

    private var currentPresence: PresenceState = .activeDesk
    private var currentActivity: ActivityState = .idle
    private var pendingPresence: PresenceState?
    private var pendingTicks: Int = 0
    private var activeDeskSince: Date?
    private var lastAirpodsConnected: Bool = false
    private var lastAirpodsDisconnectedAt: Date?
    private var hasProcessedSample: Bool = false

    public init(
        bleAwayRSSIThreshold: Int = -80,
        flowThresholdSeconds: Double = 180,
        debounceTicks: Int = 3
    ) {
        self.bleAwayRSSIThreshold = bleAwayRSSIThreshold
        self.flowThresholdSeconds = flowThresholdSeconds
        self.debounceTicks = max(1, debounceTicks)
    }

    public mutating func process(_ sample: SignalSample) -> (DesktopState, [StateEvent]) {
        trackAirpodsTransition(sample)

        let rawPresence = inferPresence(sample)
        let isStrongInstant = sample.screenLocked
            || (sample.lidAngleDeg.map { $0 < 25 } ?? false)
            || sample.micInUse

        var events: [StateEvent] = []
        let previousPresence = currentPresence
        let previousActivity = currentActivity

        if !hasProcessedSample {
            hasProcessedSample = true
            currentPresence = rawPresence
            pendingPresence = nil
            pendingTicks = 0
            if rawPresence == .activeDesk { activeDeskSince = sample.timestamp }
            if rawPresence == .meeting {
                events.append(StateEvent(timestamp: sample.timestamp, kind: .meetingStarted, toPresence: .meeting))
            }
        } else if rawPresence != currentPresence {
            if isStrongInstant {
                commitPresence(rawPresence, from: previousPresence, at: sample.timestamp, events: &events)
            } else if pendingPresence == rawPresence {
                pendingTicks += 1
                if pendingTicks >= debounceTicks {
                    commitPresence(rawPresence, from: previousPresence, at: sample.timestamp, events: &events)
                }
            } else {
                pendingPresence = rawPresence
                pendingTicks = 1
            }
        } else {
            pendingPresence = nil
            pendingTicks = 0
        }

        if currentPresence == .activeDesk {
            if activeDeskSince == nil { activeDeskSince = sample.timestamp }
        } else {
            activeDeskSince = nil
        }

        currentActivity = inferActivity(sample, presence: currentPresence)
        if previousActivity == .flow && currentActivity != .flow {
            events.append(StateEvent(timestamp: sample.timestamp, kind: .flowEnded, fromPresence: previousPresence, toPresence: currentPresence))
        } else if previousActivity != .flow && currentActivity == .flow {
            events.append(StateEvent(timestamp: sample.timestamp, kind: .flowStarted, fromPresence: previousPresence, toPresence: currentPresence, detail: sample.frontmostApp))
        }

        let state = DesktopState(
            timestamp: sample.timestamp,
            presence: currentPresence,
            activity: currentActivity,
            posture: sample.airpodsPosture ?? .unknown,
            place: inferPlace(sample),
            inMeeting: sample.micInUse,
            confidence: computeConfidence(sample),
            frontmostApp: sample.frontmostApp,
            windowTitle: sample.windowTitle,
            lidAngleDeg: sample.lidAngleDeg,
            bleRSSI: sample.bleRSSI,
            activeProbes: activeProbeKinds(sample),
            probeHealths: sample.probeHealths
        )
        return (state, events)
    }

    private mutating func trackAirpodsTransition(_ sample: SignalSample) {
        if lastAirpodsConnected && !sample.airpodsConnected {
            lastAirpodsDisconnectedAt = sample.timestamp
        } else if sample.airpodsConnected {
            lastAirpodsDisconnectedAt = nil
        }
        lastAirpodsConnected = sample.airpodsConnected
    }

    private mutating func commitPresence(
        _ next: PresenceState,
        from previous: PresenceState,
        at timestamp: Date,
        events: inout [StateEvent]
    ) {
        currentPresence = next
        pendingPresence = nil
        pendingTicks = 0

        if previous == .meeting && next != .meeting {
            events.append(StateEvent(timestamp: timestamp, kind: .meetingEnded, fromPresence: previous, toPresence: next))
        }
        if next == .meeting && previous != .meeting {
            events.append(StateEvent(timestamp: timestamp, kind: .meetingStarted, fromPresence: previous, toPresence: next))
        }
        if (next == .away || next == .carrying) && previous != .away && previous != .carrying {
            events.append(StateEvent(timestamp: timestamp, kind: .userLeft, fromPresence: previous, toPresence: next))
        }
        if (previous == .away || previous == .carrying) && next != .away && next != .carrying {
            events.append(StateEvent(timestamp: timestamp, kind: .userReturned, fromPresence: previous, toPresence: next))
        }
        if next == .carrying && previous != .carrying {
            events.append(StateEvent(timestamp: timestamp, kind: .carryingStarted, fromPresence: previous, toPresence: next))
        }
        if next == .phoneDistraction && previous != .phoneDistraction {
            events.append(StateEvent(timestamp: timestamp, kind: .phoneDistraction, fromPresence: previous, toPresence: next))
        }
    }

    private func inferPresence(_ sample: SignalSample) -> PresenceState {
        if sample.imuCarrying == true { return .carrying }
        if sample.screenLocked { return .away }
        if let lid = sample.lidAngleDeg, lid < 25 { return .away }
        if let rssi = sample.bleRSSI, rssi <= bleAwayRSSIThreshold, sample.idleSeconds >= 15 { return .away }

        let vib = sample.imuVibrationRMS ?? 0
        if sample.idleSeconds >= 120 && !sample.micInUse && !sample.audioPlaying && vib < 0.015 {
            return .away
        }
        if sample.micInUse { return .meeting }

        let stolenByPhone = lastAirpodsDisconnectedAt.map {
            sample.timestamp.timeIntervalSince($0) <= 60
        } ?? false
        if sample.idleSeconds >= 20 && !sample.micInUse
            && (sample.airpodsPosture == .lookingDown || stolenByPhone)
        {
            return .phoneDistraction
        }
        if sample.idleSeconds >= 15 && !sample.micInUse && sample.airpodsPosture == .turnedAway {
            return .talkingNearby
        }
        if sample.idleSeconds >= 20 && !sample.micInUse && sample.airpodsPosture == .leaningBack {
            return .resting
        }
        if sample.idleSeconds < 15 { return .activeDesk }
        return .reading
    }

    private func inferActivity(_ sample: SignalSample, presence: PresenceState) -> ActivityState {
        guard presence == .activeDesk else { return .idle }
        let backspace = sample.backspaceRatio ?? 0
        let switches = sample.appSwitchesPerMin ?? 0
        let impactBoost = (sample.imuPeakImpact ?? 0) > 0.35
        if backspace >= 0.25 || switches >= 8 || (impactBoost && backspace >= 0.18) {
            return .struggling
        }
        if let since = activeDeskSince,
           sample.timestamp.timeIntervalSince(since) >= flowThresholdSeconds,
           switches <= 2,
           backspace < 0.18
        {
            return .flow
        }
        return .steady
    }

    private func inferPlace(_ sample: SignalSample) -> PlaceKind {
        if sample.screenMirroring { return .presenting }
        if sample.externalDisplay { return .deskDocked }
        if !sample.onACPower && sample.displayCount == 1 { return .mobile }
        return .unknown
    }

    private func activeProbeKinds(_ sample: SignalSample) -> [ProbeKind] {
        if !sample.probeHealths.isEmpty {
            return sample.probeHealths
                .filter { $0.status == .active }
                .map(\.kind)
        }
        var kinds: [ProbeKind] = [.workspace, .input]
        if sample.micInUse || sample.audioPlaying || sample.airpodsConnected { kinds.append(.audio) }
        if sample.imuVibrationRMS != nil || sample.imuCarrying != nil { kinds.append(.imu) }
        if sample.lidAngleDeg != nil { kinds.append(.lid) }
        if sample.ambientLight != nil { kinds.append(.als) }
        if sample.airpodsPosture != nil { kinds.append(.airpods) }
        if sample.bleRSSI != nil { kinds.append(.ble) }
        return kinds
    }

    private func computeConfidence(_ sample: SignalSample) -> Double {
        let active = Set(activeProbeKinds(sample))
        var score = 0.0
        if active.contains(.workspace) || active.contains(.input) || active.isEmpty { score += 0.45 }
        if active.contains(.audio) { score += 0.10 }
        if active.contains(.imu) || active.contains(.lid) { score += 0.15 }
        if active.contains(.airpods) { score += 0.15 }
        if active.contains(.ble) { score += 0.15 }
        return min(1.0, (score * 100).rounded() / 100)
    }
}

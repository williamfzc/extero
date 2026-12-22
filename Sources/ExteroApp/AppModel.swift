// MainActor view model driving Extero's menu bar sensing loop, persistence, and quick actions.
// Connects ExteroSensors and ExteroCore to PopoverView with zero business logic inside views.

import AppKit
import ExteroCore
import ExteroSensors
import Foundation
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var state: DesktopState?
    @Published private(set) var summary: DaySummary
    @Published private(set) var recentEvents: [StateEvent] = []
    @Published private(set) var segments: [TimelineSegment] = []
    @Published private(set) var isPaused = false
    @Published private(set) var stateStartedAt = Date()

    let store: TimelineStore
    private let hub: SensorHub
    private var engine: StateFusionEngine
    private var timer: Timer?
    private var sampleInterval: Double = 1.0
    private var activeSegment: TimelineSegment?
    private var lastPresence: PresenceState?
    private var lastAudioMode: AudioMode?

    init() {
        let store = TimelineStore()
        self.store = store
        let config = store.loadConfig()
        self.hub = SensorHub(config: config)
        self.engine = StateFusionEngine(bleAwayRSSIThreshold: config.bleAwayRSSIThreshold)

        let today = TimelineStore.dateString(for: Date())
        let day = store.loadDay(dateString: today)
        self.segments = day.segments
        self.recentEvents = Array(day.events.suffix(5).reversed())
        self.summary = DaySummaryBuilder.build(date: today, segments: day.segments, events: day.events)
        self.state = store.readState()

        hub.start()
        tick()
        sampleInterval = max(1.0, config.sampleIntervalSeconds)
        startTimer(interval: sampleInterval)
    }

    func togglePause() {
        isPaused.toggle()
        if isPaused {
            flushActiveSegment()
        } else {
            tick()
        }
    }

    func copyStateJSON() {
        guard let state else { return }
        let encoder = TimelineStore.makeEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(state),
              let text = String(data: data, encoding: .utf8) else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    func openHomeFolder() {
        try? store.ensureDirectories()
        NSWorkspace.shared.open(store.homeURL)
    }

    func shutdown() {
        timer?.invalidate()
        timer = nil
        flushActiveSegment()
        hub.stop()
    }

    private func startTimer(interval: Double) {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tick()
            }
        }
    }

    private func tick() {
        guard !isPaused else { return }
        let now = Date()
        let sample = hub.sample(now: now)
        let (nextState, events) = engine.process(sample)

        if nextState.presence != lastPresence || nextState.audioMode != lastAudioMode {
            lastPresence = nextState.presence
            lastAudioMode = nextState.audioMode
            stateStartedAt = now
        }

        state = nextState
        try? store.writeState(nextState)
        updateActiveSegment(state: nextState, at: now)

        for event in events {
            try? store.append(event: event)
        }

        let today = TimelineStore.dateString(for: now)
        let day = store.loadDay(dateString: today)
        var displaySegments = day.segments
        if let seg = activeSegment {
            displaySegments.append(seg)
            displaySegments = TimelineStore.mergeContiguous(displaySegments)
        }
        segments = displaySegments
        recentEvents = Array(day.events.suffix(5).reversed())
        summary = DaySummaryBuilder.build(
            date: today,
            segments: displaySegments,
            events: day.events,
            activeProbes: nextState.activeProbes
        )
    }

    private func updateActiveSegment(state: DesktopState, at now: Date) {
        if var seg = activeSegment {
            let sameDay = TimelineStore.dateString(for: seg.start) == TimelineStore.dateString(for: now)
            let sameShape = seg.presence == state.presence
                && seg.audioMode == state.audioMode
                && seg.place == state.place
                && seg.frontmostApp == state.frontmostApp
                && seg.bundleId == state.bundleId
                && seg.micClients == state.micClients
            if sameDay && sameShape {
                seg.end = max(seg.end, now)
                activeSegment = seg
                return
            }
            if sameDay && now.timeIntervalSince(seg.end) <= max(5.0, sampleInterval * 3) {
                seg.end = max(seg.end, now)
                activeSegment = seg
            }
            flushActiveSegment()
        }
        activeSegment = TimelineSegment(
            start: now,
            end: now.addingTimeInterval(sampleInterval),
            presence: state.presence,
            audioMode: state.audioMode,
            place: state.place,
            frontmostApp: state.frontmostApp,
            bundleId: state.bundleId,
            micClients: state.micClients
        )
    }

    private func flushActiveSegment() {
        guard let seg = activeSegment else { return }
        activeSegment = nil
        try? store.append(segment: seg)
    }

    var stateLabel: String {
        if isPaused { return "Paused" }
        guard let state else { return "Starting" }
        switch state.presence {
        case .active: return "Active"
        case .idle: return "Idle"
        case .carrying: return "Carrying"
        case .away: return "Away"
        }
    }

    var needsAttention: Bool {
        !permissionWarnings.isEmpty
    }

    var permissionWarnings: [ProbeHealth] {
        (state?.probeHealths ?? []).filter { $0.status == .permissionRequired }
    }
}

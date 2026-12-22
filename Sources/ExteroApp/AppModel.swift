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
    private let config: ExteroConfig
    private let hub: SensorHub
    private var engine: StateFusionEngine
    private var tracker = SegmentTracker(checkpointSeconds: 30)
    private var timer: Timer?
    private var sampleInterval: Double
    private var currentDay: String
    private var persistedSegments: [TimelineSegment] = []
    private var persistedEvents: [StateEvent] = []
    private var lastPresence: PresenceState?
    private var lastAudioMode: AudioMode?
    private var termObservers: [NSObjectProtocol] = []
    private var didShutdown = false

    init() {
        let store = TimelineStore()
        self.store = store
        let config = store.loadConfig()
        self.config = config
        self.sampleInterval = max(1.0, config.sampleIntervalSeconds)
        self.hub = SensorHub(config: config)
        self.engine = StateFusionEngine(bleAwayRSSIThreshold: config.bleAwayRSSIThreshold)

        let today = TimelineStore.dateString(for: Date())
        self.currentDay = today
        let day = store.loadDay(dateString: today)
        self.persistedSegments = day.segments
        self.persistedEvents = day.events
        self.segments = day.segments
        self.recentEvents = Array(day.events.suffix(5).reversed())
        self.summary = DaySummaryBuilder.build(date: today, segments: day.segments, events: day.events)
        self.state = store.readState()

        signal(SIGPIPE, SIG_IGN)
        installTerminationObservers()
        hub.start()
        tick()
        startTimer(interval: sampleInterval)
    }

    private func installTerminationObservers() {
        let appObs = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.shutdown() }
        }
        let powerObs = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.shutdown() }
        }
        termObservers = [appObs, powerObs]
    }

    func togglePause() {
        isPaused.toggle()
        if isPaused {
            timer?.invalidate()
            timer = nil
            flushSegment(at: Date())
            hub.stop()
            stateStartedAt = Date()
        } else {
            stateStartedAt = Date()
            hub.start()
            tick()
            startTimer(interval: sampleInterval)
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
        guard !didShutdown else { return }
        didShutdown = true
        timer?.invalidate()
        timer = nil
        for obs in termObservers {
            NotificationCenter.default.removeObserver(obs)
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
        termObservers.removeAll()
        flushSegment(at: Date())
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
        let today = TimelineStore.dateString(for: now)
        let sample = hub.sample(now: now)
        let (nextState, events) = engine.process(sample)

        if nextState.presence != lastPresence || nextState.audioMode != lastAudioMode {
            lastPresence = nextState.presence
            lastAudioMode = nextState.audioMode
            stateStartedAt = now
        }

        state = nextState
        try? store.writeState(nextState)

        if let flushed = tracker.update(state: nextState, at: now, interval: sampleInterval) {
            recordFlushedSegment(flushed)
        }

        if today != currentDay {
            currentDay = today
            let day = store.loadDay(dateString: today)
            persistedSegments = day.segments
            persistedEvents = day.events
        }

        for event in events {
            try? store.append(event: event)
            if TimelineStore.dateString(for: event.timestamp) == currentDay {
                persistedEvents.append(event)
            }
            if let cmd = config.webhookCommand, !cmd.isEmpty {
                Self.fireWebhook(command: cmd, event: event)
            }
        }

        refreshDisplayState(activeProbes: nextState.activeProbes)
    }

    private func flushSegment(at now: Date) {
        if let flushed = tracker.flush(at: now, maxGap: max(5.0, sampleInterval * 3)) {
            recordFlushedSegment(flushed)
            refreshDisplayState(activeProbes: state?.activeProbes ?? [])
        }
    }

    private func recordFlushedSegment(_ segment: TimelineSegment) {
        try? store.append(segment: segment)
        if TimelineStore.dateString(for: segment.start) == currentDay {
            persistedSegments.append(segment)
            persistedSegments = TimelineStore.mergeContiguous(persistedSegments)
        }
    }

    private func refreshDisplayState(activeProbes: [ProbeKind]) {
        var display = persistedSegments
        if let seg = tracker.activeSegment, TimelineStore.dateString(for: seg.start) == currentDay {
            display.append(seg)
            display = TimelineStore.mergeContiguous(display)
        }
        segments = display
        recentEvents = Array(persistedEvents.suffix(5).reversed())
        summary = DaySummaryBuilder.build(
            date: currentDay,
            segments: display,
            events: persistedEvents,
            activeProbes: activeProbes
        )
    }

    private static func fireWebhook(command: String, event: StateEvent) {
        guard let data = try? TimelineStore.makeEncoder().encode(event) else { return }
        DispatchQueue.global(qos: .utility).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", command]
            let stdin = Pipe()
            process.standardInput = stdin
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            let timer = DispatchSource.makeTimerSource()
            timer.schedule(deadline: .now() + 10)
            timer.setEventHandler { if process.isRunning { process.terminate() } }
            timer.resume()
            defer { timer.cancel() }
            do {
                try process.run()
                try stdin.fileHandleForWriting.write(contentsOf: data)
                try stdin.fileHandleForWriting.close()
                process.waitUntilExit()
            } catch {}
        }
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

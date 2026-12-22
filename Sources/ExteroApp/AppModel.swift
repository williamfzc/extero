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
        self.recentEvents = Array(DisplayFormatting.filterDisplayEvents(day.events).suffix(5).reversed())
        self.summary = DaySummaryBuilder.build(date: today, segments: day.segments, events: day.events)
        self.state = store.readState()

        signal(SIGPIPE, SIG_IGN)
        installTerminationObservers()
        hub.start()
        tick()
        startTimer(interval: sampleInterval)
    }

    private func installTerminationObservers() {
        let appObs = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.shutdown() } }
        let powerObs = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.shutdown() } }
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
        recentEvents = Array(DisplayFormatting.filterDisplayEvents(persistedEvents).suffix(5).reversed())
        summary = DaySummaryBuilder.build(date: currentDay, segments: display, events: persistedEvents, activeProbes: activeProbes)
    }

    var liveTodaySnapshot: (date: String, segments: [TimelineSegment], events: [StateEvent]) {
        (currentDay, segments, persistedEvents)
    }

    private static func fireWebhook(command: String, event: StateEvent) {
        guard let data = try? TimelineStore.makeEncoder().encode(event) else { return }
        DispatchQueue.global(qos: .utility).async {
        let process = Process(); process.executableURL = URL(fileURLWithPath: "/bin/sh"); process.arguments = ["-c", command]
        let stdin = Pipe(); process.standardInput = stdin
        process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
        let timer = DispatchSource.makeTimerSource(); timer.schedule(deadline: .now() + 10)
        timer.setEventHandler { if process.isRunning { process.terminate() } }; timer.resume()
        defer { timer.cancel() }
        try? process.run(); try? stdin.fileHandleForWriting.write(contentsOf: data); try? stdin.fileHandleForWriting.close()
        if process.isRunning { process.waitUntilExit() }
        }
    }

    var stateLabel: String {
        if isPaused { return "已暂停" }
        guard let state else { return "启动中" }
        return switch state.presence {
        case .active: "正在使用"
        case .idle: "看屏空闲"
        case .carrying: "移动中"
        case .away: "已离开"
        }
    }

    var needsAttention: Bool { !permissionWarnings.isEmpty }
    var topApps: [AppDuration] { Array(summary.topApps.filter { summary.totalTrackedSeconds < 60 || $0.seconds >= 15 }.prefix(4)) }

    var headerMetaLabel: String {
        guard let s = state else { return "" }
        let count = "\(s.activeProbes.count)/\(ProbeKind.allCases.count) 探针"
        return switch s.place {
        case .deskDocked: "外接屏工位 · \(count)"
        case .mobile: "移动办公 · \(count)"
        case .presenting: "投屏演示 · \(count)"
        case .unknown: count
        }
    }

    var probeSummaryTooltip: String {
        guard let s = state, !s.activeProbes.isEmpty else { return "暂无在线探针" }
        return "在线探针：" + s.activeProbes.map(DisplayFormatting.probeDisplayName).joined(separator: "、")
    }

    var contextCues: [String] {
        guard let s = state else { return [] }
        var items: [String] = []
        if let cue = DisplayFormatting.audioCue(mode: s.audioMode, micClients: s.micClients, outputClients: s.audioOutputClients) {
            items.append(cue)
        }
        let postureMap: [PostureState: String] = [.facing: "正对屏幕", .lookingDown: "低头", .turnedAway: "转头", .leaningBack: "后仰", .still: "头部静止", .notWorn: "未佩戴耳机"]
        if let label = postureMap[s.posture] { items.append(label) }
        if let lid = s.lidAngleDeg, (lid < 90 || items.isEmpty) { items.append(String(format: "开合 %.0f°", lid)) }
        if let rssi = s.bleRSSI { items.append("蓝牙 \(rssi) dBm") }
        return items
    }

    func formatEventDetail(_ detail: String?) -> String? {
        DisplayFormatting.formatEventDetail(detail)
    }

    var permissionWarnings: [ProbeHealth] {
        (state?.probeHealths ?? []).filter { $0.status == .permissionRequired }
    }
}

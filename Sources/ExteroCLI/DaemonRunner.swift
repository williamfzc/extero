// Headless 1 Hz sensing daemon driving SensorHub -> StateFusionEngine -> TimelineStore.
// Flushes active segments cleanly on SIGINT/SIGTERM and runs optional webhookCommand on events.

import Dispatch
import ExteroCore
import ExteroSensors
import Foundation

final class DaemonRunner: @unchecked Sendable {
    private let store: TimelineStore
    private let config: ExteroConfig
    private let interval: Double
    private let hub: SensorHub
    private var engine: StateFusionEngine
    private var tracker = SegmentTracker(checkpointSeconds: 30)
    private var running = true
    private let lock = NSLock()
    private var signalSources: [DispatchSourceSignal] = []

    init(store: TimelineStore, intervalOverride: Double? = nil) {
        self.store = store
        let loaded = store.loadConfig()
        self.config = loaded
        self.interval = max(0.5, intervalOverride ?? loaded.sampleIntervalSeconds)
        self.hub = SensorHub(config: loaded)
        self.engine = StateFusionEngine(bleAwayRSSIThreshold: loaded.bleAwayRSSIThreshold)
    }

    func run() {
        installSignalHandlers()
        hub.start()
        defer {
            flushActiveSegment(at: Date())
            hub.stop()
            signalSources.forEach { $0.cancel() }
        }

        FileHandle.standardError.write(Data("extero: running (interval=\(interval)s, home=\(store.homeURL.path))\n".utf8))

        while isRunning() {
            tick()
            let deadline = Date().addingTimeInterval(interval)
            while isRunning() && Date() < deadline {
                RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.1))
            }
        }
        FileHandle.standardError.write(Data("extero: stopped\n".utf8))
    }

    private func isRunning() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return running
    }

    private func stop() {
        lock.lock()
        running = false
        lock.unlock()
    }

    private func installSignalHandlers() {
        signal(SIGPIPE, SIG_IGN)
        for sig in [SIGINT, SIGTERM] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { [weak self] in
                self?.stop()
            }
            source.resume()
            signalSources.append(source)
        }
    }

    private func tick() {
        let now = Date()
        let sample = hub.sample(now: now)
        let (state, events) = engine.process(sample)

        do {
            try store.writeState(state)
        } catch {
            FileHandle.standardError.write(Data("extero: failed to write state.json: \(error)\n".utf8))
        }

        if let flushed = tracker.update(state: state, at: now, interval: interval) {
            persist(segment: flushed)
        }

        for event in events {
            do {
                try store.append(event: event)
            } catch {
                FileHandle.standardError.write(Data("extero: failed to append event: \(error)\n".utf8))
            }
            if let cmd = config.webhookCommand, !cmd.isEmpty {
                fireWebhook(command: cmd, event: event)
            }
        }
    }

    private func flushActiveSegment(at now: Date) {
        if let flushed = tracker.flush(at: now, maxGap: max(5.0, interval * 3)) {
            persist(segment: flushed)
        }
    }

    private func persist(segment: TimelineSegment) {
        do {
            try store.append(segment: segment)
        } catch {
            FileHandle.standardError.write(Data("extero: failed to flush segment: \(error)\n".utf8))
        }
    }

    private func fireWebhook(command: String, event: StateEvent) {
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
            } catch {
                FileHandle.standardError.write(Data("extero: webhook failed: \(error)\n".utf8))
            }
        }
    }
}

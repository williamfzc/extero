// Stateful event rule evaluator and serial shell runner with stat-based events.json hot-reload.
// Lives in ExteroSensors so ExteroCore stays pure Foundation with zero Process side effects.

import ExteroCore
import Foundation

public final class HookRunner: @unchecked Sendable {
    private static let execQueue = DispatchQueue(label: "extero.hooks", qos: .utility)
    private static let timerQueue = DispatchQueue(label: "extero.hook.timer", qos: .utility)
    private static let ignoreSIGPIPE: Void = { _ = signal(SIGPIPE, SIG_IGN) }()

    private struct FileStamp: Equatable {
        let sec: Int
        let nsec: Int
        let size: off_t
        let inode: ino_t
    }

    private let store: TimelineStore
    private let lock = NSLock()
    private var rules: [EventRule] = []
    private var labelsByID: [String: String] = [:]
    private var fileStamp: FileStamp?
    private var didCheckFile = false
    private var engine = EventEngine()

    public init(store: TimelineStore) {
        self.store = store
        lock.lock()
        reloadIfNeededUnlocked()
        lock.unlock()
    }

    public func reset() {
        lock.lock()
        engine.reset()
        lock.unlock()
    }

    public func label(for ruleId: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return labelsByID[ruleId]
    }

    public func process(state: DesktopState) -> [StateEvent] {
        lock.lock()
        reloadIfNeededUnlocked()
        let matches = engine.evaluate(rules: rules, state: state)
        lock.unlock()

        var recorded: [StateEvent] = []
        for match in matches {
            if match.rule.record {
                recorded.append(match.event)
            }
            if let cmd = match.rule.command, !cmd.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Self.dispatch(rule: match.rule, payload: match.payload, store: store)
            }
        }
        return recorded
    }

    private func reloadIfNeededUnlocked() {
        let currentStamp = Self.readStamp(path: store.eventsURL.path)
        guard !didCheckFile || currentStamp != fileStamp else { return }
        didCheckFile = true
        fileStamp = currentStamp

        guard currentStamp != nil else {
            rules = []
            labelsByID = [:]
            return
        }
        if let decoded = TimelineStore.decodeEventRules(store.eventsRawData()) {
            rules = decoded
            var labels: [String: String] = [:]
            for rule in decoded {
                if let label = rule.label, !label.isEmpty {
                    labels[rule.id] = label
                }
            }
            labelsByID = labels
        }
    }

    private static func readStamp(path: String) -> FileStamp? {
        var st = stat()
        guard stat(path, &st) == 0 else { return nil }
        return FileStamp(
            sec: st.st_mtimespec.tv_sec,
            nsec: st.st_mtimespec.tv_nsec,
            size: st.st_size,
            inode: st.st_ino
        )
    }

    public static func dispatch(rule: EventRule, payload: EventPayload, store: TimelineStore) {
        execQueue.async {
            guard store.loadConfig().allowHooks else { return }
            guard let command = rule.command?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !command.isEmpty,
                  let data = try? TimelineStore.makeEncoder().encode(payload) else { return }
            runCommand(ruleId: rule.id, command: command, stdinData: data)
        }
    }

    private static func runCommand(ruleId: String, command: String, stdinData: Data) {
        _ = ignoreSIGPIPE
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        let stdin = Pipe()
        process.standardInput = stdin
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        final class ProcState: @unchecked Sendable {
            private let lock = NSLock()
            private var exited = false
            private var timedOut = false
            private var killItem: DispatchWorkItem?

            func terminateIfRunning(_ process: Process, queue: DispatchQueue) {
                lock.lock()
                guard !exited else { lock.unlock(); return }
                timedOut = true
                let pid = process.processIdentifier
                if pid > 0 { kill(pid, SIGTERM) }
                let item = DispatchWorkItem { [weak self] in self?.killIfRunning(process) }
                killItem = item
                lock.unlock()
                queue.asyncAfter(deadline: .now() + 2, execute: item)
            }

            private func killIfRunning(_ process: Process) {
                lock.lock()
                defer { lock.unlock() }
                guard !exited else { return }
                let pid = process.processIdentifier
                if pid > 0 { kill(pid, SIGKILL) }
            }

            @discardableResult
            func markExited() -> Bool {
                lock.lock()
                exited = true
                let wasTimedOut = timedOut
                let item = killItem
                killItem = nil
                lock.unlock()
                item?.cancel()
                return wasTimedOut
            }
        }

        let procState = ProcState()
        var timeoutItem: DispatchWorkItem?
        defer {
            procState.markExited()
            timeoutItem?.cancel()
        }

        do {
            try process.run()
            let item = DispatchWorkItem { procState.terminateIfRunning(process, queue: timerQueue) }
            timeoutItem = item
            timerQueue.asyncAfter(deadline: .now() + 15, execute: item)
            try? stdin.fileHandleForWriting.write(contentsOf: stdinData)
            try? stdin.fileHandleForWriting.close()
            process.waitUntilExit()
            let didTimeout = procState.markExited()
            if didTimeout {
                writeStderr("extero: event rule '\(ruleId)' timed out after 15s\n")
            } else if process.terminationReason == .uncaughtSignal {
                writeStderr("extero: event rule '\(ruleId)' terminated by signal \(process.terminationStatus)\n")
            } else if process.terminationStatus != 0 {
                writeStderr("extero: event rule '\(ruleId)' exited with status \(process.terminationStatus)\n")
            }
        } catch {
            writeStderr("extero: event rule '\(ruleId)' failed to launch: \(error.localizedDescription)\n")
        }
    }

    private static func writeStderr(_ message: String) {
        try? FileHandle.standardError.write(contentsOf: Data(message.utf8))
    }
}

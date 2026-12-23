// Serial shell runner with hook hot-reload and state-change tracking for matched EventHooks.
// Lives in ExteroSensors so ExteroCore stays pure Foundation with zero Process side effects.

import ExteroCore
import Foundation

public final class HookRunner: @unchecked Sendable {
    private static let execQueue = DispatchQueue(label: "extero.hooks", qos: .utility)
    private static let timerQueue = DispatchQueue(label: "extero.hook.timer", qos: .utility)
    private static let ignoreSIGPIPE: Void = { _ = signal(SIGPIPE, SIG_IGN) }()

    private let store: TimelineStore
    private let lock = NSLock()
    private var hooks: [EventHook] = []
    private var hooksData: Data?
    private var didLoadHooks = false
    private var previousState: DesktopState?

    public init(store: TimelineStore) {
        self.store = store
    }

    public func reset() {
        lock.lock()
        previousState = nil
        lock.unlock()
    }

    public func dispatch(state: DesktopState, events: [StateEvent]) {
        lock.lock()
        let changed = EventHook.hasStateChange(state: state, previousState: previousState)
        guard !events.isEmpty || changed else {
            previousState = state
            lock.unlock()
            return
        }

        let raw = store.hooksRawData()
        if !didLoadHooks || raw != hooksData {
            didLoadHooks = true
            hooksData = raw
            if let decoded = TimelineStore.decodeHooks(raw) {
                hooks = decoded
            }
        }

        let matches = EventHook.match(hooks: hooks, events: events, state: state, previousState: previousState)
        previousState = state
        lock.unlock()

        for match in matches {
            Self.dispatch(hook: match.hook, payload: match.payload, store: store)
        }
    }

    public static func dispatch(hook: EventHook, payload: HookPayload, store: TimelineStore) {
        execQueue.async {
            guard store.loadConfig().allowHooks else { return }
            let command = hook.command.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !command.isEmpty, let data = try? TimelineStore.makeEncoder().encode(payload) else { return }
            runCommand(hookId: hook.id, command: command, stdinData: data)
        }
    }

    private static func runCommand(hookId: String, command: String, stdinData: Data) {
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
                writeStderr("extero: hook '\(hookId)' timed out after 15s\n")
            } else if process.terminationReason == .uncaughtSignal {
                writeStderr("extero: hook '\(hookId)' terminated by signal \(process.terminationStatus)\n")
            } else if process.terminationStatus != 0 {
                writeStderr("extero: hook '\(hookId)' exited with status \(process.terminationStatus)\n")
            }
        } catch {
            writeStderr("extero: hook '\(hookId)' failed to launch: \(error.localizedDescription)\n")
        }
    }

    private static func writeStderr(_ message: String) {
        try? FileHandle.standardError.write(contentsOf: Data(message.utf8))
    }
}

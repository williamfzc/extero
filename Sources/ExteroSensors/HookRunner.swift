// Asynchronous shell runner delivering HookPayload JSON over stdin for matched EventHooks.
// Lives in ExteroSensors so ExteroCore stays pure Foundation with zero Process side effects.

import ExteroCore
import Foundation

public enum HookRunner {
    private static let timerQueue = DispatchQueue(label: "extero.hook.timer", qos: .utility)

    public static func dispatch(hook: EventHook, payload: HookPayload, store: TimelineStore) {
        DispatchQueue.global(qos: .utility).async {
            guard store.loadConfig().allowHooks else { return }
            let command = hook.command.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !command.isEmpty, let data = try? TimelineStore.makeEncoder().encode(payload) else { return }
            runCommand(command, stdinData: data)
        }
    }

    private static func runCommand(_ command: String, stdinData: Data) {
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
            private var killItem: DispatchWorkItem?

            func terminateIfRunning(_ process: Process, queue: DispatchQueue) {
                lock.lock()
                guard !exited else { lock.unlock(); return }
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

            func markExited() {
                lock.lock()
                exited = true
                let item = killItem
                killItem = nil
                lock.unlock()
                item?.cancel()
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
            procState.markExited()
        } catch {
            return
        }
    }
}

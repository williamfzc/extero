// Minimal event hook models, matcher, validation, and locked JSON persistence for Extero.
// Replaces the trigger rule DSL inside ExteroCore (pure Foundation, zero OS or network imports).

import Foundation

public struct EventHook: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var on: [String]
    public var command: String

    public init(id: String, on: [String], command: String) {
        self.id = id
        self.on = on
        self.command = command
    }

    public static func isValidTrigger(_ token: String) -> Bool {
        token == "*" || token == "stateChanged" || EventKind(rawValue: token) != nil
    }

    public static func hasStateChange(state: DesktopState, previousState: DesktopState?) -> Bool {
        guard let prev = previousState else { return false }
        return state.presence != prev.presence || state.audioMode != prev.audioMode || state.place != prev.place
    }

    public static func match(
        hooks: [EventHook],
        events: [StateEvent],
        state: DesktopState,
        previousState: DesktopState?
    ) -> [(hook: EventHook, payload: HookPayload)] {
        guard !hooks.isEmpty else { return [] }
        var out: [(EventHook, HookPayload)] = []
        for event in events {
            let name = event.kind.rawValue
            for hook in hooks where hook.on.contains("*") || hook.on.contains(name) {
                out.append((hook, HookPayload(timestamp: event.timestamp, hookId: hook.id, trigger: name, event: event, state: state)))
            }
        }
        if hasStateChange(state: state, previousState: previousState) {
            for hook in hooks where hook.on.contains("stateChanged") {
                out.append((hook, HookPayload(timestamp: state.timestamp, hookId: hook.id, trigger: "stateChanged", event: nil, state: state)))
            }
        }
        return out
    }

    public static func fromMCPArguments(_ args: [String: Any], allowHooks: Bool = true) throws -> EventHook {
        func fail(_ message: String) throws -> Never {
            throw NSError(domain: "ExteroHook", code: -32602, userInfo: [NSLocalizedDescriptionKey: message])
        }
        guard allowHooks else { try fail("hooks are disabled by config.allowHooks=false") }

        let id = (args["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !id.isEmpty else { try fail("id must be a non-empty string") }

        let command = (args["command"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !command.isEmpty else { try fail("command must be a non-empty string") }

        guard let rawOn = args["on"] as? [Any], !rawOn.isEmpty else {
            try fail("on must be a non-empty array of trigger names")
        }
        var on: [String] = []
        var seen = Set<String>()
        for item in rawOn {
            guard let rawToken = item as? String else { try fail("on entries must be strings") }
            let token = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !token.isEmpty, isValidTrigger(token) else { try fail("Invalid trigger token: \(rawToken)") }
            if seen.insert(token).inserted { on.append(token) }
        }
        return EventHook(id: id, on: on, command: command)
    }
}

public struct HookPayload: Codable, Sendable, Equatable {
    public var timestamp: Date
    public var hookId: String
    public var trigger: String
    public var event: StateEvent?
    public var state: DesktopState

    public init(timestamp: Date, hookId: String, trigger: String, event: StateEvent? = nil, state: DesktopState) {
        self.timestamp = timestamp
        self.hookId = hookId
        self.trigger = trigger
        self.event = event
        self.state = state
    }
}

public extension TimelineStore {
    var hooksURL: URL { homeURL.appendingPathComponent("hooks.json") }
    var hooksLockURL: URL { homeURL.appendingPathComponent(".hooks.lock") }

    func hooksRawData() -> Data? {
        try? Data(contentsOf: hooksURL)
    }

    static func decodeHooks(_ data: Data?) -> [EventHook]? {
        guard let data else { return [] }
        return try? makeDecoder().decode([EventHook].self, from: data)
    }

    func loadHooks() -> [EventHook] {
        Self.decodeHooks(hooksRawData()) ?? []
    }

    func loadHooksOrThrow() throws -> [EventHook] {
        guard FileManager.default.fileExists(atPath: hooksURL.path) else { return [] }
        let data = try Data(contentsOf: hooksURL)
        return try Self.makeDecoder().decode([EventHook].self, from: data)
    }

    func upsertHook(_ hook: EventHook) throws {
        try withHooksLock {
            var hooks = try loadHooksOrThrow()
            if let idx = hooks.firstIndex(where: { $0.id == hook.id }) {
                hooks[idx] = hook
            } else {
                hooks.append(hook)
            }
            try saveHooksUnlocked(hooks)
        }
    }

    @discardableResult
    func deleteHook(id: String) throws -> Bool {
        try withHooksLock {
            var hooks = try loadHooksOrThrow()
            let before = hooks.count
            hooks.removeAll { $0.id == id }
            guard hooks.count != before else { return false }
            try saveHooksUnlocked(hooks)
            return true
        }
    }

    private func saveHooksUnlocked(_ hooks: [EventHook]) throws {
        try ensureDirectories()
        let encoder = Self.makeEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(hooks).write(to: hooksURL, options: .atomic)
    }

    private func withHooksLock<T>(_ body: () throws -> T) throws -> T {
        try ensureDirectories()
        let fd = open(hooksLockURL.path, O_CREAT | O_RDWR, 0o644)
        guard fd >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "Failed to open hooks lock"])
        }
        defer { close(fd) }
        while flock(fd, LOCK_EX) < 0 {
            if errno == EINTR { continue }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "Failed to acquire hooks lock"])
        }
        defer { flock(fd, LOCK_UN) }
        return try body()
    }
}

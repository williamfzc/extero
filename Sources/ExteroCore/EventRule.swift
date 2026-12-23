// Editable event rule models, validation, starter defaults, and locked JSON persistence.
// Unifies built-in events and user/agent hooks into a single events.json layer (pure Foundation).

import Foundation

public enum RuleEdge: String, Codable, Sendable, Equatable {
    case enter, exit, change
}

public enum FieldCondition: Codable, Sendable, Equatable {
    case equals(String)
    case oneOf([String])
    case bool(Bool)
    case range(lt: Double?, lte: Double?, gt: Double?, gte: Double?)
    case contains(String)

    private enum Keys: String, CodingKey { case lt, lte, gt, gte, contains }

    private struct AnyKey: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    public init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer() {
            if let v = try? single.decode(Bool.self) { self = .bool(v); return }
            if let v = try? single.decode(String.self) { self = .equals(v); return }
            if let v = try? single.decode([String].self) { self = .oneOf(v); return }
        }
        let c = try decoder.container(keyedBy: AnyKey.self)
        let keys = Set(c.allKeys.map(\.stringValue))
        if keys == ["contains"], let k = AnyKey(stringValue: "contains") {
            self = .contains(try c.decode(String.self, forKey: k)); return
        }
        guard !keys.isEmpty, keys.isSubset(of: ["lt", "lte", "gt", "gte"]) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Invalid condition keys: \(keys.sorted())"))
        }
        func num(_ name: String) throws -> Double? {
            try AnyKey(stringValue: name).flatMap { try c.decodeIfPresent(Double.self, forKey: $0) }
        }
        self = .range(lt: try num("lt"), lte: try num("lte"), gt: try num("gt"), gte: try num("gte"))
    }

    public func encode(to encoder: Encoder) throws {
        switch self {
        case .equals(let v): var c = encoder.singleValueContainer(); try c.encode(v)
        case .oneOf(let v): var c = encoder.singleValueContainer(); try c.encode(v)
        case .bool(let v): var c = encoder.singleValueContainer(); try c.encode(v)
        case .contains(let v):
            var c = encoder.container(keyedBy: Keys.self); try c.encode(v, forKey: .contains)
        case .range(let lt, let lte, let gt, let gte):
            var c = encoder.container(keyedBy: Keys.self)
            try c.encodeIfPresent(lt, forKey: .lt); try c.encodeIfPresent(lte, forKey: .lte)
            try c.encodeIfPresent(gt, forKey: .gt); try c.encodeIfPresent(gte, forKey: .gte)
        }
    }
}

public struct EventRule: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var label: String?
    public var edge: RuleEdge
    public var when: [String: FieldCondition]?
    public var watch: [String]?
    public var holdSeconds: Double?
    public var record: Bool
    public var command: String?

    public init(
        id: String, label: String? = nil, edge: RuleEdge = .enter,
        when: [String: FieldCondition]? = nil, watch: [String]? = nil,
        holdSeconds: Double? = nil, record: Bool = true, command: String? = nil
    ) {
        self.id = id; self.label = label; self.edge = edge
        self.when = when; self.watch = watch; self.holdSeconds = holdSeconds
        self.record = record; self.command = command
    }

    private enum CodingKeys: String, CodingKey {
        case id, label, edge, when, watch, holdSeconds, record, command
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        label = try c.decodeIfPresent(String.self, forKey: .label)
        when = try c.decodeIfPresent([String: FieldCondition].self, forKey: .when)
        watch = try c.decodeIfPresent([String].self, forKey: .watch)
        if let e = try c.decodeIfPresent(RuleEdge.self, forKey: .edge) {
            edge = e
        } else {
            edge = (!(watch?.isEmpty ?? true) && (when?.isEmpty ?? true)) ? .change : .enter
        }
        holdSeconds = try c.decodeIfPresent(Double.self, forKey: .holdSeconds)
        record = try c.decodeIfPresent(Bool.self, forKey: .record) ?? true
        command = try c.decodeIfPresent(String.self, forKey: .command)
    }

    public static let supportedFields: Set<String> = [
        "presence", "audioMode", "posture", "place", "frontmostApp", "bundleId", "windowTitle",
        "screenLocked", "onACPower", "idleSeconds", "displayCount", "keystrokesPerMin",
        "backspaceRatio", "appSwitchesPerMin", "lidAngleDeg", "ambientLight", "imuVibrationRMS",
        "bleRSSI", "micClients", "audioOutputClients"
    ]

    public static let starterDefaults: [EventRule] = [
        EventRule(id: "userLeft", label: "离开工位", edge: .enter, when: ["presence": .oneOf(["away", "carrying"])]),
        EventRule(id: "userReturned", label: "回到工位", edge: .exit, when: ["presence": .oneOf(["away", "carrying"])]),
        EventRule(id: "carryingStarted", label: "拿起电脑", edge: .enter, when: ["presence": .equals("carrying")]),
        EventRule(id: "duplexAudioStarted", label: "开始通话", edge: .enter, when: ["audioMode": .equals("duplex")]),
        EventRule(id: "duplexAudioEnded", label: "通话结束", edge: .exit, when: ["audioMode": .equals("duplex")])
    ]

    public func validated(allowHooks: Bool = true) throws -> EventRule {
        func fail(_ message: String) throws -> Never {
            throw NSError(domain: "ExteroEvent", code: -32602, userInfo: [NSLocalizedDescriptionKey: message])
        }
        let cleanId = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanId.isEmpty else { try fail("id must be a non-empty string") }
        let cleanLabel = label?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmptyOrNil
        let cleanCmd = command?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmptyOrNil
        if cleanCmd != nil && !allowHooks { try fail("event commands are disabled by config.allowHooks=false") }
        if let holdSeconds, (!holdSeconds.isFinite || holdSeconds < 0) { try fail("holdSeconds must be a finite number >= 0") }

        var outWhen: [String: FieldCondition]?
        var outWatch: [String]?
        if edge == .change {
            guard when?.isEmpty ?? true else { try fail("change rules must use watch instead of when") }
            guard let rawWatch = watch, !rawWatch.isEmpty else { try fail("change rules require a non-empty watch array") }
            var seen = Set<String>(), deduped: [String] = []
            for raw in rawWatch {
                let f = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard Self.supportedFields.contains(f) else { try fail("Unsupported field in watch: \(raw)") }
                if seen.insert(f).inserted { deduped.append(f) }
            }
            outWatch = deduped
        } else {
            guard watch?.isEmpty ?? true else { try fail("\(edge.rawValue) rules must use when instead of watch") }
            guard let rawWhen = when, !rawWhen.isEmpty else { try fail("\(edge.rawValue) rules require a non-empty when object") }
            for (k, cond) in rawWhen {
                guard Self.supportedFields.contains(k) else { try fail("Unsupported field in when: \(k)") }
                switch cond {
                case .oneOf(let vs) where vs.isEmpty: try fail("oneOf array for '\(k)' must be non-empty")
                case .contains(let s) where s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty: try fail("contains value for '\(k)' must be non-empty")
                case .range(let lt, let lte, let gt, let gte):
                    let bounds = [lt, lte, gt, gte].compactMap { $0 }
                    guard !bounds.isEmpty, bounds.allSatisfy(\.isFinite) else { try fail("range for '\(k)' requires a finite bound") }
                default: break
                }
            }
            outWhen = rawWhen
        }
        return EventRule(id: cleanId, label: cleanLabel, edge: edge, when: outWhen, watch: outWatch, holdSeconds: holdSeconds, record: record, command: cleanCmd)
    }

    public static func fromMCPArguments(_ args: [String: Any], allowHooks: Bool = true) throws -> EventRule {
        do {
            let data = try JSONSerialization.data(withJSONObject: args)
            return try TimelineStore.makeDecoder().decode(EventRule.self, from: data).validated(allowHooks: allowHooks)
        } catch let e as NSError where e.domain == "ExteroEvent" && e.code == -32602 {
            throw e
        } catch {
            throw NSError(domain: "ExteroEvent", code: -32602, userInfo: [NSLocalizedDescriptionKey: "Invalid event rule: \(error.localizedDescription)"])
        }
    }
}

private extension String {
    var nonEmptyOrNil: String? { isEmpty ? nil : self }
}

public struct EventPayload: Codable, Sendable, Equatable {
    public var timestamp: Date
    public var ruleId: String
    public var label: String?
    public var event: StateEvent
    public var state: DesktopState

    public init(timestamp: Date, ruleId: String, label: String? = nil, event: StateEvent, state: DesktopState) {
        self.timestamp = timestamp; self.ruleId = ruleId; self.label = label; self.event = event; self.state = state
    }
}

public extension TimelineStore {
    var eventsURL: URL { homeURL.appendingPathComponent("events.json") }
    var eventsLockURL: URL { homeURL.appendingPathComponent(".events.lock") }

    func eventsRawData() -> Data? { try? Data(contentsOf: eventsURL) }

    static func decodeEventRules(_ data: Data?) -> [EventRule]? {
        guard let data else { return [] }
        return try? makeDecoder().decode([EventRule].self, from: data)
    }

    func loadEventRules() -> [EventRule] { Self.decodeEventRules(eventsRawData()) ?? [] }

    func loadEventRulesOrThrow() throws -> [EventRule] {
        guard FileManager.default.fileExists(atPath: eventsURL.path) else { return [] }
        return try Self.makeDecoder().decode([EventRule].self, from: try Data(contentsOf: eventsURL))
    }

    func seedDefaultEventsIfMissing() throws {
        try withEventsLock {
            if !FileManager.default.fileExists(atPath: eventsURL.path) {
                try saveEventRulesUnlocked(EventRule.starterDefaults)
            }
        }
    }

    func resetEventRulesToDefaults() throws {
        try withEventsLock { try saveEventRulesUnlocked(EventRule.starterDefaults) }
    }

    func upsertEventRule(_ rule: EventRule) throws {
        try withEventsLock {
            var rules = try loadEventRulesOrThrow()
            if let idx = rules.firstIndex(where: { $0.id == rule.id }) { rules[idx] = rule } else { rules.append(rule) }
            try saveEventRulesUnlocked(rules)
        }
    }

    @discardableResult
    func deleteEventRule(id: String) throws -> Bool {
        try withEventsLock {
            var rules = try loadEventRulesOrThrow()
            let before = rules.count
            rules.removeAll { $0.id == id }
            guard rules.count != before else { return false }
            try saveEventRulesUnlocked(rules)
            return true
        }
    }

    private func saveEventRulesUnlocked(_ rules: [EventRule]) throws {
        try ensureDirectories()
        let encoder = Self.makeEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(rules).write(to: eventsURL, options: .atomic)
    }

    private func withEventsLock<T>(_ body: () throws -> T) throws -> T {
        try ensureDirectories()
        let fd = open(eventsLockURL.path, O_CREAT | O_RDWR, 0o644)
        guard fd >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "Failed to open events lock"])
        }
        defer { close(fd) }
        while flock(fd, LOCK_EX) < 0 {
            if errno == EINTR { continue }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "Failed to acquire events lock"])
        }
        defer { flock(fd, LOCK_UN) }
        return try body()
    }
}

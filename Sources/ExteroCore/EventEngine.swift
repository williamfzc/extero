// Pure rule evaluation engine turning DesktopState streams into matched StateEvents and payloads.
// Evaluates enter/exit edges, holdSeconds durations, and watched field changes in ExteroCore.

import Foundation

public struct EventMatch: Sendable, Equatable {
    public let rule: EventRule
    public let event: StateEvent
    public let payload: EventPayload
}

public struct EventEngine: Sendable {
    private struct RuleSignature: Equatable, Sendable {
        let edge: RuleEdge
        let when: [String: FieldCondition]?
        let watch: [String]?
        let holdSeconds: Double?
    }

    private struct RuleRuntime: Sendable {
        let signature: RuleSignature
        var holdSince: Date?
        var firedForCurrentHold: Bool
        var lastWatchValues: [String: String]
    }

    private var runtimes: [String: RuleRuntime] = [:]
    private var previousState: DesktopState?

    public init() {}

    public mutating func reset() {
        runtimes.removeAll()
        previousState = nil
    }

    public mutating func evaluate(rules: [EventRule], state: DesktopState) -> [EventMatch] {
        let activeIDs = Set(rules.map(\.id))
        runtimes = runtimes.filter { activeIDs.contains($0.key) }

        var matches: [EventMatch] = []
        for rule in rules {
            let sig = RuleSignature(edge: rule.edge, when: rule.when, watch: rule.watch, holdSeconds: rule.holdSeconds)
            let matched = Self.matches(rule, state: state)
            let watchSnapshot = Self.watchValues(for: rule, state: state)

            guard var rt = runtimes[rule.id], rt.signature == sig else {
                let initiallySatisfied = (rule.edge == .enter) ? matched : !matched
                runtimes[rule.id] = RuleRuntime(
                    signature: sig,
                    holdSince: nil,
                    firedForCurrentHold: initiallySatisfied,
                    lastWatchValues: watchSnapshot
                )
                continue
            }

            let shouldFire: Bool
            switch rule.edge {
            case .enter, .exit:
                let satisfied = (rule.edge == .enter) ? matched : !matched
                let hold = max(0, rule.holdSeconds ?? 0)
                if satisfied {
                    if rt.firedForCurrentHold {
                        shouldFire = false
                    } else if hold <= 0 {
                        rt.firedForCurrentHold = true
                        rt.holdSince = nil
                        shouldFire = true
                    } else {
                        let start = rt.holdSince ?? state.timestamp
                        rt.holdSince = start
                        if state.timestamp.timeIntervalSince(start) >= hold {
                            rt.firedForCurrentHold = true
                            rt.holdSince = nil
                            shouldFire = true
                        } else {
                            shouldFire = false
                        }
                    }
                } else {
                    rt.holdSince = nil
                    rt.firedForCurrentHold = false
                    shouldFire = false
                }
            case .change:
                shouldFire = watchSnapshot != rt.lastWatchValues
                rt.lastWatchValues = watchSnapshot
            }

            runtimes[rule.id] = rt

            if shouldFire {
                let detail = Self.detail(for: rule, state: state)
                let event = StateEvent(
                    timestamp: state.timestamp,
                    kind: rule.id,
                    fromPresence: previousState?.presence,
                    toPresence: state.presence,
                    detail: detail
                )
                let payload = EventPayload(
                    timestamp: state.timestamp,
                    ruleId: rule.id,
                    label: rule.label,
                    event: event,
                    state: state
                )
                matches.append(EventMatch(rule: rule, event: event, payload: payload))
            }
        }

        previousState = state
        return matches
    }

    private static func detail(for rule: EventRule, state: DesktopState) -> String? {
        let refsAudio = (rule.when?["audioMode"] != nil)
            || (rule.when?["micClients"] != nil)
            || (rule.watch?.contains("audioMode") == true)
            || (rule.watch?.contains("micClients") == true)
        guard refsAudio, !state.micClients.isEmpty else { return nil }
        return state.micClients.joined(separator: ",")
    }

    private static func matches(_ rule: EventRule, state: DesktopState) -> Bool {
        guard let when = rule.when, !when.isEmpty else { return false }
        return when.allSatisfy { field, condition in
            evaluateCondition(field: field, condition: condition, state: state)
        }
    }

    private static func evaluateCondition(field: String, condition: FieldCondition, state: DesktopState) -> Bool {
        if let value = stringField(field, state: state) {
            return matchString(value, condition: condition)
        }
        if let value = boolField(field, state: state) {
            switch condition {
            case .bool(let expected): return value == expected
            case .equals(let text): return text.lowercased() == String(value)
            default: return false
            }
        }
        if let array = arrayField(field, state: state) {
            switch condition {
            case .contains(let needle):
                let q = needle.lowercased()
                return array.contains { $0.lowercased().contains(q) }
            case .equals(let expected):
                return array.contains { $0.caseInsensitiveCompare(expected) == .orderedSame }
            case .oneOf(let options):
                return options.contains { opt in array.contains { $0.caseInsensitiveCompare(opt) == .orderedSame } }
            default:
                return false
            }
        }
        if isNumericField(field) {
            guard let num = numericField(field, state: state),
                  case .range(let lt, let lte, let gt, let gte) = condition else {
                return false
            }
            if let lt, !(num < lt) { return false }
            if let lte, !(num <= lte) { return false }
            if let gt, !(num > gt) { return false }
            if let gte, !(num >= gte) { return false }
            return true
        }
        return false
    }

    private static func matchString(_ value: String?, condition: FieldCondition) -> Bool {
        guard let value else { return false }
        switch condition {
        case .equals(let expected): return value.caseInsensitiveCompare(expected) == .orderedSame
        case .oneOf(let options): return options.contains { $0.caseInsensitiveCompare(value) == .orderedSame }
        case .contains(let needle): return value.localizedCaseInsensitiveContains(needle)
        default: return false
        }
    }

    private static func watchValues(for rule: EventRule, state: DesktopState) -> [String: String] {
        guard let fields = rule.watch, !fields.isEmpty else { return [:] }
        var out: [String: String] = [:]
        for field in fields {
            out[field] = serializedField(field, state: state)
        }
        return out
    }

    private static func serializedField(_ field: String, state: DesktopState) -> String {
        if let value = stringField(field, state: state) { return value ?? "" }
        if let value = boolField(field, state: state) { return String(value) }
        if let array = arrayField(field, state: state) { return array.joined(separator: ",") }
        if let num = numericField(field, state: state) { return String(num) }
        return ""
    }

    private static func stringField(_ field: String, state: DesktopState) -> String?? {
        switch field {
        case "presence": return .some(state.presence.rawValue)
        case "audioMode": return .some(state.audioMode.rawValue)
        case "posture": return .some(state.posture.rawValue)
        case "place": return .some(state.place.rawValue)
        case "frontmostApp": return .some(state.frontmostApp)
        case "bundleId": return .some(state.bundleId)
        case "windowTitle": return .some(state.windowTitle)
        default: return nil
        }
    }

    private static func boolField(_ field: String, state: DesktopState) -> Bool? {
        switch field {
        case "screenLocked": return state.screenLocked
        case "onACPower": return state.onACPower
        default: return nil
        }
    }

    private static func arrayField(_ field: String, state: DesktopState) -> [String]? {
        switch field {
        case "micClients": return state.micClients
        case "audioOutputClients": return state.audioOutputClients
        default: return nil
        }
    }

    private static func isNumericField(_ field: String) -> Bool {
        switch field {
        case "idleSeconds", "displayCount", "keystrokesPerMin", "backspaceRatio",
             "appSwitchesPerMin", "lidAngleDeg", "ambientLight", "imuVibrationRMS", "bleRSSI":
            return true
        default:
            return false
        }
    }

    private static func numericField(_ field: String, state: DesktopState) -> Double? {
        switch field {
        case "idleSeconds": return state.idleSeconds
        case "displayCount": return Double(state.displayCount)
        case "keystrokesPerMin": return state.keystrokesPerMin
        case "backspaceRatio": return state.backspaceRatio
        case "appSwitchesPerMin": return state.appSwitchesPerMin
        case "lidAngleDeg": return state.lidAngleDeg
        case "ambientLight": return state.ambientLight
        case "imuVibrationRMS": return state.imuVibrationRMS
        case "bleRSSI": return state.bleRSSI.map(Double.init)
        default: return nil
        }
    }
}

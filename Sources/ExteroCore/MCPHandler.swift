// Pure JSON-RPC 2.0 handler implementing Extero's Model Context Protocol (MCP) server tools.
// Decoupled from stdio so CLI wiring stays minimal and protocol contracts are unit-testable.

import Foundation

public struct MCPHandler: Sendable {
    public let store: TimelineStore
    public let version: String

    public init(store: TimelineStore, version: String = "0.1.0") {
        self.store = store
        self.version = version
    }

    public func handleLine(_ line: String) -> String? {
        guard let data = line.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data) else {
            return makeError(id: NSNull(), code: -32700, message: "Parse error")
        }
        guard let object = parsed as? [String: Any] else {
            return makeError(id: NSNull(), code: -32600, message: "Invalid Request")
        }
        guard let method = object["method"] as? String, !method.isEmpty else {
            return makeError(id: object["id"] ?? NSNull(), code: -32600, message: "Invalid Request")
        }

        let id = object["id"]
        let params = object["params"] as? [String: Any] ?? [:]

        // Notifications have no id and expect no response.
        if id == nil { return nil }

        switch method {
        case "initialize":
            let requested = params["protocolVersion"] as? String ?? ""
            let supported = ["2024-11-05", "2025-03-26", "2025-06-18"]
            let negotiated = supported.contains(requested) ? requested : "2025-06-18"
            return makeResult(id: id!, result: [
                "protocolVersion": negotiated,
                "capabilities": ["tools": [:] as [String: Any]],
                "serverInfo": ["name": "extero", "version": version]
            ])
        case "ping":
            return makeResult(id: id!, result: [:] as [String: Any])
        case "tools/list":
            return makeResult(id: id!, result: ["tools": Self.toolDefinitions()])
        case "tools/call":
            return handleToolCall(id: id!, params: params)
        default:
            return makeError(id: id!, code: -32601, message: "Method not found: \(method)")
        }
    }

    private func handleToolCall(id: Any, params: [String: Any]) -> String {
        guard let name = params["name"] as? String else {
            return makeError(id: id, code: -32602, message: "Missing tool name")
        }
        let args = params["arguments"] as? [String: Any] ?? [:]
        let today = TimelineStore.dateString(for: Date())
        let date: String
        if let rawDate = args["date"] as? String, !rawDate.isEmpty {
            guard TimelineStore.isValidDateString(rawDate) else {
                return makeError(id: id, code: -32602, message: "Invalid date format; expected YYYY-MM-DD")
            }
            date = rawDate
        } else {
            date = today
        }

        switch name {
        case "extero_get_state":
            guard let state = store.readState() else {
                return toolText(id: id, text: "{\"error\":\"No state recorded yet. Run `extero run` or Extero.app.\"}", isError: true)
            }
            return toolJSON(id: id, value: state)

        case "extero_get_timeline":
            let day = store.loadDay(dateString: date)
            let appFilter = (args["app"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let filteredSegments = appFilter.isEmpty ? day.segments : day.segments.filter {
                ($0.frontmostApp?.localizedCaseInsensitiveContains(appFilter) ?? false)
                    || ($0.bundleId?.localizedCaseInsensitiveContains(appFilter) ?? false)
            }
            struct TimelinePayload: Codable {
                let date: String
                let segments: [TimelineSegment]
                let events: [StateEvent]
            }
            return toolJSON(id: id, value: TimelinePayload(date: date, segments: filteredSegments, events: day.events))

        case "extero_get_summary":
            let startRaw = (args["startDate"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let endRaw = (args["endDate"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            if startRaw != nil || endRaw != nil {
                let start = startRaw ?? endRaw!
                let end = endRaw ?? startRaw!
                guard TimelineStore.isValidDateString(start), TimelineStore.isValidDateString(end) else {
                    return makeError(id: id, code: -32602, message: "Invalid startDate/endDate format; expected YYYY-MM-DD")
                }
                let dates = DaySummaryBuilder.datesBetween(start: start, end: end)
                guard !dates.isEmpty else {
                    return makeError(id: id, code: -32602, message: "startDate must be on or before endDate")
                }
                return toolJSON(id: id, value: DaySummaryBuilder.buildRange(dates: dates, store: store))
            }
            if let days = Self.parseInt(args["days"]), days >= 2 {
                let anchor = DaySummaryBuilder.dateFromString(date) ?? Date()
                let dates = DaySummaryBuilder.recentDates(endingAt: anchor, days: days)
                return toolJSON(id: id, value: DaySummaryBuilder.buildRange(dates: dates, store: store))
            }
            let day = store.loadDay(dateString: date)
            let probes = date == today ? (store.readState()?.activeProbes ?? []) : []
            let summary = DaySummaryBuilder.build(date: date, segments: day.segments, events: day.events, activeProbes: probes)
            return toolJSON(id: id, value: summary)

        case "extero_list_events":
            let limit = max(1, Self.parseInt(args["limit"]) ?? 50)
            let day = store.loadDay(dateString: date)
            return toolJSON(id: id, value: Array(day.events.suffix(limit)))

        case "extero_list_event_rules":
            do {
                return toolJSON(id: id, value: try store.loadEventRulesOrThrow())
            } catch {
                return makeError(id: id, code: -32603, message: error.localizedDescription)
            }

        case "extero_set_event_rule":
            do {
                let rule = try EventRule.fromMCPArguments(args, allowHooks: store.loadConfig().allowHooks)
                try store.upsertEventRule(rule)
                return toolJSON(id: id, value: rule)
            } catch {
                let code = (error as NSError).code == -32602 ? -32602 : -32603
                return makeError(id: id, code: code, message: error.localizedDescription)
            }

        case "extero_delete_event_rule":
            guard let ruleId = (args["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !ruleId.isEmpty else {
                return makeError(id: id, code: -32602, message: "id is required")
            }
            do {
                let deleted = try store.deleteEventRule(id: ruleId)
                return toolJSON(id: id, value: DeleteResult(deleted: deleted, id: ruleId))
            } catch {
                return makeError(id: id, code: -32603, message: error.localizedDescription)
            }

        default:
            return makeError(id: id, code: -32602, message: "Unknown tool: \(name)")
        }
    }

    private struct DeleteResult: Codable {
        let deleted: Bool
        let id: String
    }

    private static func parseInt(_ raw: Any?) -> Int? {
        guard let num = raw as? NSNumber, String(cString: num.objCType) != "c" else { return nil }
        return num.intValue
    }

    public static func toolDefinitions() -> [[String: Any]] {
        let dateSchema: [String: Any] = ["type": "string", "description": "Local date in YYYY-MM-DD format (defaults to today)."]
        return [
            [
                "name": "extero_get_state",
                "description": "Return the latest factual DesktopState (presence, audioMode, posture, place, idleSeconds, micClients, sensor readings).",
                "inputSchema": ["type": "object", "properties": [:] as [String: Any]]
            ],
            [
                "name": "extero_get_timeline",
                "description": "Return merged factual TimelineSegments and StateEvents for a date, optionally filtered by app name or bundle ID.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "date": dateSchema,
                        "app": ["type": "string", "description": "Optional case-insensitive app name or bundle ID filter."]
                    ]
                ]
            ],
            [
                "name": "extero_get_summary",
                "description": "Return DaySummary for a single date, or RangeSummary when days (>=2) or startDate/endDate is provided.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "date": dateSchema,
                        "days": ["type": "integer", "description": "Optional trailing day count (1-90) ending on date."],
                        "startDate": ["type": "string", "description": "Optional inclusive range start YYYY-MM-DD."],
                        "endDate": ["type": "string", "description": "Optional inclusive range end YYYY-MM-DD."]
                    ]
                ]
            ],
            [
                "name": "extero_list_events",
                "description": "Return recent verified StateEvents for a date.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "date": dateSchema,
                        "limit": ["type": "integer", "description": "Maximum number of trailing events (default 50)."]
                    ]
                ]
            ],
            [
                "name": "extero_list_event_rules",
                "description": "List all EventRules configured in events.json (starter defaults and agent/user rules share the same format).",
                "inputSchema": ["type": "object", "properties": [:] as [String: Any]]
            ],
            [
                "name": "extero_set_event_rule",
                "description": "Create or update an EventRule in events.json. Matches DesktopState fields (presence, audioMode, posture, place, frontmostApp, bundleId, windowTitle, screenLocked, onACPower, idleSeconds, displayCount, keystrokesPerMin, backspaceRatio, appSwitchesPerMin, lidAngleDeg, ambientLight, imuVibrationRMS, bleRSSI, micClients, audioOutputClients) and optionally records StateEvents and/or runs a shell command with EventPayload JSON on stdin.",
                "inputSchema": [
                    "type": "object",
                    "required": ["id"],
                    "properties": [
                        "id": ["type": "string", "description": "Unique rule ID (also written as StateEvent.kind)."],
                        "label": ["type": "string", "description": "Optional display label shown in UI."],
                        "edge": ["type": "string", "enum": ["enter", "exit", "change"], "description": "Trigger edge (defaults to change if watch is set, else enter)."],
                        "when": ["type": "object", "description": "AND-ed field conditions for enter/exit rules: string, array of strings, bool, {\"contains\":\"...\"}, or range {\"lt\":N,\"lte\":N,\"gt\":N,\"gte\":N}."],
                        "watch": ["type": "array", "items": ["type": "string"], "description": "Field names watched by change rules."],
                        "holdSeconds": ["type": "number", "description": "Optional duration >= 0 that enter/exit condition must persist before firing."],
                        "record": ["type": "boolean", "description": "Whether to append matched StateEvents to daily JSONL (default true)."],
                        "command": ["type": "string", "description": "Optional shell command executed via /bin/sh -c with EventPayload JSON on stdin."]
                    ]
                ]
            ],
            [
                "name": "extero_delete_event_rule",
                "description": "Delete an EventRule by ID from events.json.",
                "inputSchema": ["type": "object", "required": ["id"], "properties": ["id": ["type": "string"]]]
            ]
        ]
    }

    private func toolJSON<T: Encodable>(id: Any, value: T) -> String {
        let encoder = TimelineStore.makeEncoder()
        let text = (try? encoder.encode(value)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        return toolText(id: id, text: text)
    }

    private func toolText(id: Any, text: String, isError: Bool = false) -> String {
        var result: [String: Any] = ["content": [["type": "text", "text": text]]]
        if isError { result["isError"] = true }
        return makeResult(id: id, result: result)
    }

    private func makeResult(id: Any, result: [String: Any]) -> String {
        serialize(["jsonrpc": "2.0", "id": id, "result": result])
    }

    private func makeError(id: Any, code: Int, message: String) -> String {
        serialize(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]])
    }

    private func serialize(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              let string = String(data: data, encoding: .utf8) else {
            return "{\"jsonrpc\":\"2.0\",\"id\":null,\"error\":{\"code\":-32603,\"message\":\"Serialization failed\"}}"
        }
        return string
    }
}

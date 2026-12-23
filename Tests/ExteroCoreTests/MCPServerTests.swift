// Contract tests for MCPHandler JSON-RPC 2.0 responses across all seven Extero MCP tools.
// Drives handleLine directly against an isolated temp TimelineStore.

import ExteroCore
import Foundation
import XCTest

final class MCPServerTests: XCTestCase {
    func testInitializeListAndCallAllTools() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("extero-mcp-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url) }

        let store = TimelineStore(homeURL: url)
        let handler = MCPHandler(store: store, version: "0.1.0")

        // Missing state returns MCP isError: true
        let missingResp = try decode(handler.handleLine(#"{"jsonrpc":"2.0","id":10,"method":"tools/call","params":{"name":"extero_get_state","arguments":{}}}"#))
        XCTAssertEqual((missingResp["result"] as? [String: Any])?["isError"] as? Bool, true)

        // Invalid JSON -> -32700; missing method -> -32600 preserving id
        let parseErr = try decode(handler.handleLine("{bad json"))
        XCTAssertEqual((parseErr["error"] as? [String: Any])?["code"] as? Int, -32700)
        let reqErr = try decode(handler.handleLine(#"{"jsonrpc":"2.0","id":42}"#))
        XCTAssertEqual((reqErr["error"] as? [String: Any])?["code"] as? Int, -32600)
        XCTAssertEqual(reqErr["id"] as? Int, 42)

        // Invalid date (path traversal) -> -32602
        let dateErr = try decode(handler.handleLine(#"{"jsonrpc":"2.0","id":43,"method":"tools/call","params":{"name":"extero_get_timeline","arguments":{"date":"../../etc/passwd"}}}"#))
        XCTAssertEqual((dateErr["error"] as? [String: Any])?["code"] as? Int, -32602)

        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let date = TimelineStore.dateString(for: t0)

        try store.writeState(DesktopState(
            timestamp: t0,
            presence: .active,
            audioMode: .micInput,
            posture: .facing,
            place: .deskDocked,
            screenLocked: false,
            idleSeconds: 1.5,
            frontmostApp: "Cursor",
            bundleId: "com.todesktop.cursor",
            micClients: ["com.bytedance.inputmethod.doubaoime"],
            lidAngleDeg: 127.0,
            ambientLight: 117.5,
            activeProbes: [.workspace, .input, .audio, .lid, .als]
        ))
        try store.append(segment: TimelineSegment(
            start: t0,
            end: t0.addingTimeInterval(300),
            presence: .active,
            audioMode: .micInput,
            place: .deskDocked,
            frontmostApp: "Cursor",
            bundleId: "com.todesktop.cursor",
            micClients: ["com.bytedance.inputmethod.doubaoime"]
        ))
        try store.append(event: StateEvent(timestamp: t0, kind: "micStarted", toPresence: .active, detail: "com.bytedance.inputmethod.doubaoime"))

        // Notification returns nil
        XCTAssertNil(handler.handleLine(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#))

        // Initialize negotiates supported protocol version and falls back to latest
        let initResp = try decode(handler.handleLine(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26"}}"#))
        XCTAssertEqual((initResp["result"] as? [String: Any])?["protocolVersion"] as? String, "2025-03-26")

        let fallbackResp = try decode(handler.handleLine(#"{"jsonrpc":"2.0","id":9,"method":"initialize","params":{"protocolVersion":"2099-01-01"}}"#))
        XCTAssertEqual((fallbackResp["result"] as? [String: Any])?["protocolVersion"] as? String, "2025-06-18")

        // tools/list
        let listResp = try decode(handler.handleLine(#"{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}"#))
        let tools = ((listResp["result"] as? [String: Any])?["tools"] as? [[String: Any]]) ?? []
        XCTAssertEqual(tools.count, 7)

        // extero_get_state
        let stateText = try callTool(handler, id: 3, name: "extero_get_state", args: [:])
        XCTAssertTrue(stateText.contains("Cursor"))
        XCTAssertTrue(stateText.contains("com.bytedance.inputmethod.doubaoime"))
        XCTAssertTrue(stateText.contains("\"audioMode\":\"micInput\""))

        // extero_get_timeline
        let timelineText = try callTool(handler, id: 4, name: "extero_get_timeline", args: ["date": date])
        XCTAssertTrue(timelineText.contains("micStarted"))

        // extero_get_summary for historical date must NOT leak today's activeProbes
        let summaryText = try callTool(handler, id: 5, name: "extero_get_summary", args: ["date": date])
        XCTAssertTrue(summaryText.contains("\"activeSeconds\":300"))
        XCTAssertTrue(summaryText.contains("\"micSeconds\":300"))
        XCTAssertTrue(summaryText.contains("\"activeProbes\":[]"))

        // extero_get_timeline with app filter
        let filteredText = try callTool(handler, id: 7, name: "extero_get_timeline", args: ["date": date, "app": "cursor"])
        XCTAssertTrue(filteredText.contains("Cursor"))
        let emptyText = try callTool(handler, id: 8, name: "extero_get_timeline", args: ["date": date, "app": "nonexistent"])
        XCTAssertTrue(emptyText.contains("\"segments\":[]"))

        // extero_get_summary with days range and startDate/endDate validation
        let rangeText = try callTool(handler, id: 11, name: "extero_get_summary", args: ["date": date, "days": 7])
        XCTAssertTrue(rangeText.contains("\"daysCount\":7"))
        XCTAssertTrue(rangeText.contains("\"trackedDays\":1"))
        XCTAssertTrue(rangeText.contains("\"activeSeconds\":300"))

        let spanText = try callTool(handler, id: 12, name: "extero_get_summary", args: ["startDate": date, "endDate": date])
        XCTAssertTrue(spanText.contains("\"daysCount\":1"))
        XCTAssertTrue(spanText.contains("\"activeSeconds\":300"))

        let badSpan = try decode(handler.handleLine(#"{"jsonrpc":"2.0","id":13,"method":"tools/call","params":{"name":"extero_get_summary","arguments":{"startDate":"2026-12-25","endDate":"2026-12-20"}}}"#))
        XCTAssertEqual((badSpan["error"] as? [String: Any])?["code"] as? Int, -32602)

        // extero_list_events
        let eventsText = try callTool(handler, id: 6, name: "extero_list_events", args: ["date": date, "limit": 10])
        XCTAssertTrue(eventsText.contains("micStarted"))

        // Event rule MCP tools: set, list, delete, validation errors, and allowHooks gate
        let setText = try callTool(handler, id: 14, name: "extero_set_event_rule", args: [
            "id": "meeting-end",
            "label": "会议结束",
            "edge": "exit",
            "when": ["audioMode": "duplex"],
            "holdSeconds": 5,
            "command": "cat >/dev/null"
        ])
        XCTAssertTrue(setText.contains("meeting-end"))

        let listRules = try callTool(handler, id: 15, name: "extero_list_event_rules", args: [:])
        XCTAssertTrue(listRules.contains("duplex"))

        let delText = try callTool(handler, id: 16, name: "extero_delete_event_rule", args: ["id": "meeting-end"])
        XCTAssertTrue(delText.contains("\"deleted\":true"))

        let invalidPayloads: [[String: Any]] = [
            ["id": "", "when": ["presence": "away"]],
            ["id": "r1", "edge": "enter", "when": [:] as [String: Any]],
            ["id": "r2", "edge": "enter", "when": ["nonexistentField": "x"]],
            ["id": "r3", "edge": "change", "when": ["presence": "away"]],
            ["id": "r4", "edge": "enter", "when": ["ambientLight": ["lt": 10]], "holdSeconds": -1]
        ]
        for (idx, badArgs) in invalidPayloads.enumerated() {
            let req = try JSONSerialization.data(withJSONObject: [
                "jsonrpc": "2.0", "id": 100 + idx, "method": "tools/call",
                "params": ["name": "extero_set_event_rule", "arguments": badArgs]
            ])
            let resp = try decode(handler.handleLine(String(data: req, encoding: .utf8)!))
            XCTAssertEqual((resp["error"] as? [String: Any])?["code"] as? Int, -32602, "Expected -32602 for case \(idx)")
        }

        // allowHooks: false allows command-less rules and rejects rules with command
        try #"{"allowHooks": false}"#.write(to: store.configURL, atomically: true, encoding: .utf8)
        let allowedText = try callTool(handler, id: 119, name: "extero_set_event_rule", args: [
            "id": "dim", "when": ["ambientLight": ["lt": 15]]
        ])
        XCTAssertTrue(allowedText.contains("dim"))

        let blockedReq = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": 120, "method": "tools/call",
            "params": ["name": "extero_set_event_rule", "arguments": ["id": "r5", "when": ["presence": "away"], "command": "echo hi"]]
        ])
        let blockedResp = try decode(handler.handleLine(String(data: blockedReq, encoding: .utf8)!))
        XCTAssertEqual((blockedResp["error"] as? [String: Any])?["code"] as? Int, -32602)
    }

    func testListEventRulesReturnsInternalErrorOnCorruptFile() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("extero-mcp-corrupt-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url) }

        let store = TimelineStore(homeURL: url)
        let handler = MCPHandler(store: store, version: "0.1.0")

        let emptyText = try callTool(handler, id: 1, name: "extero_list_event_rules", args: [:])
        XCTAssertEqual(emptyText, "[]")

        try "{corrupt json".write(to: store.eventsURL, atomically: true, encoding: .utf8)
        let errResp = try decode(handler.handleLine(#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"extero_list_event_rules","arguments":{}}}"#))
        XCTAssertEqual((errResp["error"] as? [String: Any])?["code"] as? Int, -32603)
    }

    private func decode(_ line: String?) throws -> [String: Any] {
        let unwrapped = try XCTUnwrap(line)
        let data = try XCTUnwrap(unwrapped.data(using: .utf8))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func callTool(_ handler: MCPHandler, id: Int, name: String, args: [String: Any]) throws -> String {
        let payload: [String: Any] = [
            "jsonrpc": "2.0",
            "id": id,
            "method": "tools/call",
            "params": ["name": name, "arguments": args]
        ]
        let reqData = try JSONSerialization.data(withJSONObject: payload)
        let reqLine = String(data: reqData, encoding: .utf8)!
        let resp = try decode(handler.handleLine(reqLine))
        let content = ((resp["result"] as? [String: Any])?["content"] as? [[String: Any]]) ?? []
        return try XCTUnwrap(content.first?["text"] as? String)
    }
}

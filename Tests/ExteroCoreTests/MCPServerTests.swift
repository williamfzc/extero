// Contract tests for MCPHandler JSON-RPC 2.0 responses across all four Extero MCP tools.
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
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let date = TimelineStore.dateString(for: t0)

        try store.writeState(DesktopState(
            timestamp: t0,
            presence: .activeDesk,
            activity: .flow,
            posture: .facing,
            place: .deskDocked,
            inMeeting: false,
            confidence: 0.70,
            frontmostApp: "Cursor"
        ))
        try store.append(segment: TimelineSegment(start: t0, end: t0.addingTimeInterval(300), presence: .activeDesk, activity: .flow, place: .deskDocked, frontmostApp: "Cursor"))
        try store.append(event: StateEvent(timestamp: t0, kind: .flowStarted, toPresence: .activeDesk, detail: "Cursor"))

        let handler = MCPHandler(store: store, version: "0.1.0")

        // Notification returns nil
        XCTAssertNil(handler.handleLine(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#))

        // Initialize
        let initResp = try decode(handler.handleLine(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}"#))
        let initResult = initResp["result"] as? [String: Any]
        XCTAssertEqual(initResult?["protocolVersion"] as? String, "2024-11-05")

        // tools/list
        let listResp = try decode(handler.handleLine(#"{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}"#))
        let tools = ((listResp["result"] as? [String: Any])?["tools"] as? [[String: Any]]) ?? []
        XCTAssertEqual(tools.count, 4)

        // extero_get_state
        let stateText = try callTool(handler, id: 3, name: "extero_get_state", args: [:])
        XCTAssertTrue(stateText.contains("Cursor"))

        // extero_get_timeline
        let timelineText = try callTool(handler, id: 4, name: "extero_get_timeline", args: ["date": date])
        XCTAssertTrue(timelineText.contains("flowStarted"))

        // extero_get_summary
        let summaryText = try callTool(handler, id: 5, name: "extero_get_summary", args: ["date": date])
        XCTAssertTrue(summaryText.contains("\"flowSeconds\":300"))

        // extero_list_events
        let eventsText = try callTool(handler, id: 6, name: "extero_list_events", args: ["date": date, "limit": 10])
        XCTAssertTrue(eventsText.contains("flowStarted"))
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

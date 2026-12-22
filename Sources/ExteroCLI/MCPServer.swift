// Thin newline-delimited JSON-RPC 2.0 stdio transport wrapping ExteroCore's MCPHandler.
// Writes strictly protocol lines to stdout and flushes immediately.

import ExteroCore
import Foundation

enum MCPServer {
    static func run(store: TimelineStore, version: String) {
        let handler = MCPHandler(store: store, version: version)
        while let line = readLine(strippingNewline: true) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            if let response = handler.handleLine(trimmed) {
                fputs(response + "\n", stdout)
                fflush(stdout)
            }
        }
    }
}

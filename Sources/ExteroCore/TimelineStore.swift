// Local-first JSON & JSONL persistence for Extero under $EXTERO_HOME (default ~/.extero).
// Writes state.json atomically and appends segments and events to days/YYYY-MM-DD.jsonl.

import Foundation

public enum DayRecord: Codable, Sendable, Equatable {
    case segment(TimelineSegment)
    case event(StateEvent)

    private enum CodingKeys: String, CodingKey {
        case type, segment, event
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try container.decode(String.self, forKey: .type)
        switch kind {
        case "segment":
            self = .segment(try container.decode(TimelineSegment.self, forKey: .segment))
        case "event":
            self = .event(try container.decode(StateEvent.self, forKey: .event))
        default:
            throw DecodingError.dataCorruptedError(forKey: .type, in: container, debugDescription: "Unknown record type: \(kind)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .segment(let seg):
            try container.encode("segment", forKey: .type)
            try container.encode(seg, forKey: .segment)
        case .event(let evt):
            try container.encode("event", forKey: .type)
            try container.encode(evt, forKey: .event)
        }
    }
}

public struct TimelineStore: Sendable {
    public let homeURL: URL
    private var fm: FileManager { FileManager.default }

    public init(homeURL: URL? = nil) {
        if let homeURL {
            self.homeURL = homeURL
        } else if let env = ProcessInfo.processInfo.environment["EXTERO_HOME"], !env.isEmpty {
            self.homeURL = URL(fileURLWithPath: env, isDirectory: true)
        } else {
            self.homeURL = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".extero", isDirectory: true)
        }
    }

    public var stateURL: URL { homeURL.appendingPathComponent("state.json") }
    public var configURL: URL { homeURL.appendingPathComponent("config.json") }
    public var daysURL: URL { homeURL.appendingPathComponent("days", isDirectory: true) }

    public func dayFileURL(for dateString: String) -> URL {
        daysURL.appendingPathComponent("\(dateString).jsonl")
    }

    public static func dateString(for date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 1970, comps.month ?? 1, comps.day ?? 1)
    }

    public static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    public static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    public func ensureDirectories() throws {
        try fm.createDirectory(at: daysURL, withIntermediateDirectories: true)
    }

    public func writeState(_ state: DesktopState) throws {
        try ensureDirectories()
        let encoder = Self.makeEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(state)
        let tmpURL = homeURL.appendingPathComponent(".state.json.tmp")
        try data.write(to: tmpURL, options: .atomic)
        if fm.fileExists(atPath: stateURL.path) {
            _ = try fm.replaceItemAt(stateURL, withItemAt: tmpURL)
        } else {
            try fm.moveItem(at: tmpURL, to: stateURL)
        }
    }

    public func readState() -> DesktopState? {
        guard let data = try? Data(contentsOf: stateURL) else { return nil }
        return try? Self.makeDecoder().decode(DesktopState.self, from: data)
    }

    public func loadConfig() -> ExteroConfig {
        guard let data = try? Data(contentsOf: configURL),
              let config = try? Self.makeDecoder().decode(ExteroConfig.self, from: data) else {
            return .default
        }
        return config
    }

    public func saveConfig(_ config: ExteroConfig) throws {
        try ensureDirectories()
        let encoder = Self.makeEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(config)
        try data.write(to: configURL, options: .atomic)
    }

    public func append(segment: TimelineSegment) throws {
        let date = Self.dateString(for: segment.start)
        try append(record: .segment(segment), dateString: date)
    }

    public func append(event: StateEvent) throws {
        let date = Self.dateString(for: event.timestamp)
        try append(record: .event(event), dateString: date)
    }

    public func append(record: DayRecord, dateString: String) throws {
        try ensureDirectories()
        let url = dayFileURL(for: dateString)
        let encoder = Self.makeEncoder()
        var line = try encoder.encode(record)
        line.append(0x0A)
        if fm.fileExists(atPath: url.path) {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
        } else {
            try line.write(to: url, options: .atomic)
        }
    }

    public func loadDay(dateString: String) -> (segments: [TimelineSegment], events: [StateEvent]) {
        let url = dayFileURL(for: dateString)
        guard let content = try? String(contentsOf: url, encoding: .utf8) else {
            return ([], [])
        }
        let decoder = Self.makeDecoder()
        var rawSegments: [TimelineSegment] = []
        var events: [StateEvent] = []

        for line in content.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let data = line.data(using: .utf8),
                  let record = try? decoder.decode(DayRecord.self, from: data) else {
                continue
            }
            switch record {
            case .segment(let seg): rawSegments.append(seg)
            case .event(let evt): events.append(evt)
            }
        }
        return (Self.mergeContiguous(rawSegments), events.sorted { $0.timestamp < $1.timestamp })
    }

    public static func mergeContiguous(_ segments: [TimelineSegment], maxGapSeconds: Double = 2.0) -> [TimelineSegment] {
        let sorted = segments.sorted { $0.start < $1.start }
        var merged: [TimelineSegment] = []
        for seg in sorted {
            if let last = merged.last,
               last.presence == seg.presence,
               last.audioMode == seg.audioMode,
               last.place == seg.place,
               last.frontmostApp == seg.frontmostApp,
               last.bundleId == seg.bundleId,
               last.micClients == seg.micClients,
               seg.start.timeIntervalSince(last.end) <= maxGapSeconds
            {
                var updated = last
                updated.end = max(last.end, seg.end)
                merged[merged.count - 1] = updated
            } else {
                merged.append(seg)
            }
        }
        return merged
    }
}

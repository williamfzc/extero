// Local-first JSON & JSONL persistence plus SegmentTracker under $EXTERO_HOME (default ~/.extero).
// Writes state.json atomically and appends validated YYYY-MM-DD segment and event records.

import Foundation

public enum DayRecord: Codable, Sendable, Equatable {
    case segment(TimelineSegment)
    case event(StateEvent)

    private enum CodingKeys: String, CodingKey { case type, segment, event }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try c.decode(String.self, forKey: .type)
        switch kind {
        case "segment": self = .segment(try c.decode(TimelineSegment.self, forKey: .segment))
        case "event": self = .event(try c.decode(StateEvent.self, forKey: .event))
        default: throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "Unknown record type: \(kind)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .segment(let seg):
            try c.encode("segment", forKey: .type)
            try c.encode(seg, forKey: .segment)
        case .event(let evt):
            try c.encode("event", forKey: .type)
            try c.encode(evt, forKey: .event)
        }
    }
}

public struct SegmentTracker: Sendable {
    public private(set) var activeSegment: TimelineSegment?
    public let checkpointSeconds: Double

    public init(checkpointSeconds: Double = 30.0) {
        self.checkpointSeconds = max(1.0, checkpointSeconds)
    }

    public mutating func update(state: DesktopState, at now: Date, interval: Double) -> TimelineSegment? {
        let maxGap = max(5.0, interval * 3)
        guard var seg = activeSegment else {
            activeSegment = Self.makeSegment(state: state, at: now)
            return nil
        }

        let sameDay = TimelineStore.dateString(for: seg.start) == TimelineStore.dateString(for: now)
        let isContiguous = now.timeIntervalSince(seg.end) <= maxGap
        let sameShape = Self.matches(seg, state)

        if sameDay && sameShape && isContiguous {
            seg.end = max(seg.end, now)
            if seg.durationSeconds >= checkpointSeconds {
                activeSegment = Self.makeSegment(state: state, at: now)
                return seg
            }
            activeSegment = seg
            return nil
        }

        if sameDay && isContiguous {
            seg.end = max(seg.end, now)
        } else if !sameDay && isContiguous {
            seg.end = max(seg.end, Calendar.current.startOfDay(for: now))
        }
        activeSegment = Self.makeSegment(state: state, at: now)
        return seg.durationSeconds > 0 ? seg : nil
    }

    public mutating func flush(at now: Date? = nil, maxGap: Double = 5.0) -> TimelineSegment? {
        guard var seg = activeSegment else { return nil }
        activeSegment = nil
        if let now,
           TimelineStore.dateString(for: seg.start) == TimelineStore.dateString(for: now),
           now.timeIntervalSince(seg.end) <= maxGap {
            seg.end = max(seg.end, now)
        }
        return seg.durationSeconds > 0 ? seg : nil
    }

    private static func matches(_ seg: TimelineSegment, _ state: DesktopState) -> Bool {
        if seg.presence == .away || seg.presence == .carrying {
            return seg.presence == state.presence && seg.audioMode == state.audioMode
        }
        return seg.presence == state.presence
            && seg.audioMode == state.audioMode
            && seg.place == state.place
            && seg.frontmostApp == state.frontmostApp
            && seg.bundleId == state.bundleId
            && seg.micClients == state.micClients
    }

    private static func makeSegment(state: DesktopState, at now: Date) -> TimelineSegment {
        TimelineSegment(
            start: now, end: now, presence: state.presence, audioMode: state.audioMode,
            place: state.place, frontmostApp: state.frontmostApp,
            bundleId: state.bundleId, micClients: state.micClients
        )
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

    public func listDates() -> [String] {
        guard let names = try? fm.contentsOfDirectory(atPath: daysURL.path) else { return [] }
        return names
            .filter { $0.hasSuffix(".jsonl") }
            .map { String($0.dropLast(6)) }
            .filter { Self.isValidDateString($0) }
            .sorted()
    }

    public static func isValidDateString(_ value: String) -> Bool {
        let bytes = Array(value.utf8)
        guard bytes.count == 10, bytes[4] == 45, bytes[7] == 45 else { return false }
        let digitIndices = [0, 1, 2, 3, 5, 6, 8, 9]
        guard digitIndices.allSatisfy({ bytes[$0] >= 48 && bytes[$0] <= 57 }) else { return false }
        guard let month = Int(value.dropFirst(5).prefix(2)), (1...12).contains(month),
              let day = Int(value.suffix(2)), (1...31).contains(day) else { return false }
        return true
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
        try data.write(to: stateURL, options: .atomic)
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
        try encoder.encode(config).write(to: configURL, options: .atomic)
    }

    public func append(segment: TimelineSegment) throws {
        try append(record: .segment(segment), dateString: Self.dateString(for: segment.start))
    }

    public func append(event: StateEvent) throws {
        try append(record: .event(event), dateString: Self.dateString(for: event.timestamp))
    }

    public func append(record: DayRecord, dateString: String) throws {
        guard Self.isValidDateString(dateString) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        try ensureDirectories()
        let url = dayFileURL(for: dateString)
        var line = try Self.makeEncoder().encode(record)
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
        guard Self.isValidDateString(dateString),
              let content = try? String(contentsOf: dayFileURL(for: dateString), encoding: .utf8) else {
            return ([], [])
        }
        let decoder = Self.makeDecoder()
        var rawSegments: [TimelineSegment] = []
        var events: [StateEvent] = []
        for line in content.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let data = line.data(using: .utf8),
                  let record = try? decoder.decode(DayRecord.self, from: data) else { continue }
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
            if let last = merged.last, seg.start.timeIntervalSince(last.end) <= maxGapSeconds {
                let bothAway = (last.presence == .away && seg.presence == .away)
                    || (last.presence == .carrying && seg.presence == .carrying)
                let sameAudio = last.audioMode == seg.audioMode
                let sameRegular = !bothAway
                    && last.presence == seg.presence
                    && sameAudio
                    && last.place == seg.place
                    && last.frontmostApp == seg.frontmostApp
                    && last.bundleId == seg.bundleId
                    && last.micClients == seg.micClients
                if (bothAway && sameAudio) || sameRegular {
                    var updated = last
                    updated.end = max(last.end, seg.end)
                    if bothAway && updated.place == .unknown && seg.place != .unknown {
                        updated.place = seg.place
                    }
                    merged[merged.count - 1] = updated
                    continue
                }
            }
            merged.append(seg)
        }
        return merged
    }
}

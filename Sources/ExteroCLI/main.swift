// Entrypoint for the `extero` CLI: probe, run, status, timeline, summary, and mcp subcommands.
// Outside face sitting over ExteroCore and ExteroSensors.

import ExteroCore
import ExteroSensors
import Foundation

let exteroVersion = "0.1.0"

let args = Array(CommandLine.arguments.dropFirst())
let store = TimelineStore()

func printJSON<T: Encodable>(_ value: T) {
    let encoder = TimelineStore.makeEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    if let data = try? encoder.encode(value), let text = String(data: data, encoding: .utf8) {
        print(text)
    }
}

func flagValue(_ name: String) -> String? {
    guard let idx = args.firstIndex(of: name), idx + 1 < args.count else { return nil }
    return args[idx + 1]
}

func hasFlag(_ name: String) -> Bool {
    args.contains(name)
}

func formatDuration(_ seconds: Double) -> String {
    let total = max(0, Int(seconds.rounded()))
    let h = total / 3600
    let m = (total % 3600) / 60
    let s = total % 60
    if h > 0 { return String(format: "%dh %02dm", h, m) }
    if m > 0 { return String(format: "%dm %02ds", m, s) }
    return "\(s)s"
}

let timeFormatter: DateFormatter = {
    let fmt = DateFormatter()
    fmt.dateFormat = "HH:mm:ss"
    return fmt
}()

func formatTime(_ date: Date) -> String {
    timeFormatter.string(from: date)
}

func resolveDateFlag() -> String {
    let today = TimelineStore.dateString(for: Date())
    guard let raw = flagValue("--date") else { return today }
    guard TimelineStore.isValidDateString(raw) else {
        FileHandle.standardError.write(Data("Invalid --date value '\(raw)'; expected YYYY-MM-DD\n".utf8))
        exit(1)
    }
    return raw
}

func printUsage() {
    print("""
    extero \(exteroVersion) — local-first physical sensing layer for macOS and AI agents

    Usage:
      extero probe [--json]                 Probe available hardware and OS sensors
      extero run [--interval <sec>]         Run the headless sensing daemon
      extero status [--json]                Print latest fused DesktopState
      extero timeline [--date YYYY-MM-DD] [--app <name>] [--json]
      extero summary [--date YYYY-MM-DD] [--days <N>] [--json]
      extero events [list|set <json>|delete <id>|reset] [--json]
      extero mcp                            Run JSON-RPC 2.0 stdio MCP server
      extero --version                      Print version
    """)
}

let command = args.first ?? "help"
let wantJSON = hasFlag("--json")

switch command {
case "--version", "-v", "version":
    print("extero \(exteroVersion)")

case "help", "--help", "-h":
    printUsage()

case "probe":
    let hub = SensorHub(config: store.loadConfig())
    let sample = hub.probeOnce(dwellSeconds: 0.6)
    if wantJSON {
        printJSON(sample)
    } else {
        print("Extero Sensor Probe")
        print(String(repeating: "-", count: 56))
        for health in sample.probeHealths {
            let detail = health.detail.map { " (\($0))" } ?? ""
            let label = health.kind.rawValue.padding(toLength: 10, withPad: " ", startingAt: 0)
            let status = health.status.rawValue.padding(toLength: 18, withPad: " ", startingAt: 0)
            print("  \(label) \(status)\(detail)")
        }
        print(String(repeating: "-", count: 56))
        print("  app        \(sample.frontmostApp ?? "-")")
        print("  displays   \(sample.displayCount) (external=\(sample.externalDisplay), mirror=\(sample.screenMirroring))")
        print("  power      \(sample.onACPower ? "AC" : "Battery")")
        print("  idle       \(String(format: "%.1fs", sample.idleSeconds))")
        print("  mic/audio  micInUse=\(sample.micInUse) audioPlaying=\(sample.audioPlaying) airpods=\(sample.airpodsConnected)")
        if !sample.micClients.isEmpty { print("  micClients \(sample.micClients.joined(separator: ", "))") }
        if !sample.audioOutputClients.isEmpty { print("  audioOut   \(sample.audioOutputClients.joined(separator: ", "))") }
        if let lid = sample.lidAngleDeg { print("  lidAngle   \(String(format: "%.1f deg", lid))") }
        if let lux = sample.ambientLight { print("  ambient    \(String(format: "%.1f lux", lux))") }
        if let rms = sample.imuVibrationRMS { print("  imuRMS     \(String(format: "%.4f g", rms))") }
        if let rssi = sample.bleRSSI { print("  bleRSSI    \(rssi) dBm") }
    }

case "run":
    let interval = flagValue("--interval").flatMap(Double.init)
    let runner = DaemonRunner(store: store, intervalOverride: interval)
    withExtendedLifetime(runner) {
        runner.run()
    }

case "status":
    let state: DesktopState
    if let saved = store.readState() {
        state = saved
    } else {
        let config = store.loadConfig()
        let hub = SensorHub(config: config)
        var engine = StateFusionEngine(bleAwayRSSIThreshold: config.bleAwayRSSIThreshold)
        state = engine.process(hub.probeOnce(dwellSeconds: 0.6))
    }
    if wantJSON {
        printJSON(state)
    } else {
        print("presence   \(state.presence.rawValue)")
        print("audioMode  \(state.audioMode.rawValue)")
        print("posture    \(state.posture.rawValue)")
        print("place      \(state.place.rawValue)")
        print("locked     \(state.screenLocked)")
        print("idle       \(String(format: "%.1fs", state.idleSeconds))")
        print("app        \(state.frontmostApp ?? "-")")
        if !state.micClients.isEmpty { print("micClients \(state.micClients.joined(separator: ", "))") }
        if let lid = state.lidAngleDeg { print("lidAngle   \(String(format: "%.1f deg", lid))") }
        if let lux = state.ambientLight { print("ambient    \(String(format: "%.1f lux", lux))") }
        if let rms = state.imuVibrationRMS { print("imuRMS     \(String(format: "%.4f g", rms))") }
        if let rssi = state.bleRSSI { print("bleRSSI    \(rssi) dBm") }
        print("probes     \(state.activeProbes.map(\.rawValue).joined(separator: ", "))")
    }

case "timeline":
    let date = resolveDateFlag()
    let appFilter = flagValue("--app")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let day = store.loadDay(dateString: date)
    let segments = appFilter.isEmpty ? day.segments : day.segments.filter {
        ($0.frontmostApp?.localizedCaseInsensitiveContains(appFilter) ?? false)
            || ($0.bundleId?.localizedCaseInsensitiveContains(appFilter) ?? false)
    }
    if wantJSON {
        struct Payload: Codable {
            let date: String
            let segments: [TimelineSegment]
            let events: [StateEvent]
        }
        printJSON(Payload(date: date, segments: segments, events: day.events))
    } else {
        print("Timeline \(date)\(appFilter.isEmpty ? "" : " (app=\(appFilter))")")
        if segments.isEmpty && day.events.isEmpty {
            print("  (no records)")
        } else {
            for seg in segments {
                let app = seg.frontmostApp ?? "-"
                let mic = seg.micClients.isEmpty ? "" : " [mic: \(seg.micClients.joined(separator: ","))]"
                print("  \(formatTime(seg.start))–\(formatTime(seg.end))  \(seg.presence.rawValue)/\(seg.audioMode.rawValue)  \(app)\(mic)  (\(formatDuration(seg.durationSeconds)))")
            }
            if appFilter.isEmpty && !day.events.isEmpty {
                print("Events:")
                for evt in day.events {
                    let detail = evt.detail.map { " — \($0)" } ?? ""
                    print("  \(formatTime(evt.timestamp))  \(evt.kind)\(detail)")
                }
            }
        }
    }

case "summary":
    let today = TimelineStore.dateString(for: Date())
    let date = resolveDateFlag()
    let days = flagValue("--days").flatMap(Int.init) ?? 1
    if days >= 2 {
        let anchor = DaySummaryBuilder.dateFromString(date) ?? Date()
        let dates = DaySummaryBuilder.recentDates(endingAt: anchor, days: days)
        let range = DaySummaryBuilder.buildRange(dates: dates, store: store)
        if wantJSON {
            printJSON(range)
        } else {
            print("Summary \(range.startDate) – \(range.endDate) (\(range.trackedDays)/\(range.daysCount) days tracked)")
            print("  tracked      \(formatDuration(range.totalTrackedSeconds))")
            print("  active       \(formatDuration(range.activeSeconds))")
            print("  idle         \(formatDuration(range.idleSeconds))")
            print("  away         \(formatDuration(range.awaySeconds))")
            print("  mic          \(formatDuration(range.micSeconds))")
            print("  duplex       \(formatDuration(range.duplexAudioSeconds))")
            print("  switches     \(range.appSwitchCount)")
            let activeDays = range.days.filter { $0.totalTrackedSeconds > 0 }
            if !activeDays.isEmpty {
                print("Days:")
                for d in activeDays {
                    print("  \(d.date)  active=\(formatDuration(d.activeSeconds))  duplex=\(formatDuration(d.duplexAudioSeconds))  away=\(formatDuration(d.awaySeconds))")
                }
            }
            if !range.topApps.isEmpty {
                print("Top Apps:")
                for item in range.topApps {
                    print("  \(item.app.padding(toLength: 20, withPad: " ", startingAt: 0)) \(formatDuration(item.seconds))")
                }
            }
        }
    } else {
        let day = store.loadDay(dateString: date)
        let probes = date == today ? (store.readState()?.activeProbes ?? []) : []
        let summary = DaySummaryBuilder.build(date: date, segments: day.segments, events: day.events, activeProbes: probes)
        if wantJSON {
            printJSON(summary)
        } else {
            print("Summary \(summary.date)")
            print("  tracked      \(formatDuration(summary.totalTrackedSeconds))")
            print("  active       \(formatDuration(summary.activeSeconds))")
            print("  idle         \(formatDuration(summary.idleSeconds))")
            print("  away         \(formatDuration(summary.awaySeconds))")
            print("  mic          \(formatDuration(summary.micSeconds))")
            print("  duplex       \(formatDuration(summary.duplexAudioSeconds))")
            print("  switches     \(summary.appSwitchCount)")
            if !summary.topApps.isEmpty {
                print("Top Apps:")
                for item in summary.topApps {
                    print("  \(item.app.padding(toLength: 20, withPad: " ", startingAt: 0)) \(formatDuration(item.seconds))")
                }
            }
        }
    }

case "events":
    let rest = args.dropFirst().filter { $0 != "--json" }
    let sub = rest.first ?? "list"
    switch sub {
    case "list":
        do {
            let rules = try store.loadEventRulesOrThrow()
            if wantJSON { printJSON(rules) }
            else if rules.isEmpty { print("No event rules configured.") }
            else {
                for r in rules {
                    let lbl = r.label.map { " (\($0))" } ?? ""
                    let cmd = r.command.map { " -> \($0)" } ?? ""
                    print("  \(r.id)\(lbl)  [\(r.edge.rawValue)]\(r.record ? "" : " no-record")\(cmd)")
                }
            }
        } catch {
            FileHandle.standardError.write(Data("Failed to load event rules: \(error.localizedDescription)\n".utf8)); exit(1)
        }
    case "set":
        guard rest.count >= 2 else { FileHandle.standardError.write(Data("Usage: extero events set <json>\n".utf8)); exit(1) }
        do {
            guard let data = rest[1].data(using: .utf8),
                  let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                FileHandle.standardError.write(Data("Expected a JSON object for event rule.\n".utf8)); exit(1)
            }
            let rule = try EventRule.fromMCPArguments(obj, allowHooks: store.loadConfig().allowHooks)
            try store.upsertEventRule(rule)
            if wantJSON { printJSON(rule) } else { print("Saved event rule \(rule.id) [\(rule.edge.rawValue)]") }
        } catch {
            FileHandle.standardError.write(Data("Failed to set event rule: \(error.localizedDescription)\n".utf8)); exit(1)
        }
    case "delete":
        guard rest.count >= 2 else { FileHandle.standardError.write(Data("Usage: extero events delete <id>\n".utf8)); exit(1) }
        do {
            let ok = try store.deleteEventRule(id: rest[1])
            print(ok ? "Deleted \(rest[1])" : "Not found: \(rest[1])")
        } catch {
            FileHandle.standardError.write(Data("Failed to delete event rule: \(error.localizedDescription)\n".utf8)); exit(1)
        }
    case "reset":
        do {
            try store.resetEventRulesToDefaults()
            print("Reset events.json to starter defaults (\(EventRule.starterDefaults.count) rules).")
        } catch {
            FileHandle.standardError.write(Data("Failed to reset event rules: \(error.localizedDescription)\n".utf8)); exit(1)
        }
    default:
        FileHandle.standardError.write(Data("Unknown events subcommand: \(sub)\n".utf8)); exit(1)
    }

case "mcp":
    MCPServer.run(store: store, version: exteroVersion)

default:
    FileHandle.standardError.write(Data("Unknown command: \(command)\n".utf8))
    printUsage()
    exit(1)
}

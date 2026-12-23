<div align="center">
  <h1>Extero</h1>
  <p><strong>Local-first physical sensing layer for macOS and AI agents.</strong></p>
  <p>Give Claude Desktop, Claude Code, Cursor, and local automations real-time awareness of your physical desktop presence — without screen recording, cameras, microphone capture, or keystroke logging.</p>
  <p>
    <a href="https://github.com/williamfzc/extero/actions/workflows/test.yml"><img src="https://github.com/williamfzc/extero/actions/workflows/test.yml/badge.svg" alt="Test"></a>
    <a href="https://github.com/williamfzc/extero/releases/latest"><img src="https://img.shields.io/github/v/release/williamfzc/extero" alt="Latest Release"></a>
    <img src="https://img.shields.io/badge/macOS-14%2B-black" alt="macOS 14+">
    <img src="https://img.shields.io/badge/Swift-6.0-F05138" alt="Swift 6.0">
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue" alt="MIT License"></a>
  </p>
</div>

Extero fuses the sensors already around your Mac — workspace & display state, input cadence, process-level CoreAudio activity, Apple Silicon SPU sensors (lid angle, IMU accelerometer, ambient light), AirPods head posture, and BLE proximity — into objective, structured context exposed via a native macOS menu bar app, CLI, stdio **Model Context Protocol (MCP)** server, and user/agent-editable event rules.

**Privacy by architecture:** zero camera capture, zero microphone recording, zero screen capture/OCR, zero keystroke content logging, and zero third-party dependencies.

## Sensors & Privacy

| Probe | What It Reads | Permissions & Privacy |
| :--- | :--- | :--- |
| `workspace` | Frontmost app, lock/loginwindow state, displays, AC/battery power, optional window title | No permission required; window title uses optional Accessibility |
| `input` | System idle seconds, app switch count, optional keystroke cadence & backspace ratio | Idle works without permissions; cadence uses optional listen-only tap (no key content) |
| `audio` | Device running flags, AirPods/Beats routing, process-level `micClients` / `audioOutputClients` bundle IDs | Queries CoreAudio metadata only — never opens the microphone (no orange dot) |
| `lid` / `imu` / `als` | Apple Silicon MacBook lid angle, chassis vibration RMS / carrying motion, ambient light (lux) | Gracefully unavailable on unsupported Macs or restricted environments |
| `airpods` | Head posture (`facing`, `lookingDown`, `turnedAway`, `leaningBack`, `still`) via `CMHeadphoneMotionManager` | Optional Motion permission; enabled inside `Extero.app` bundle only |
| `ble` | Smoothed RSSI proximity for a configured Bluetooth device (`trackedBluetoothName`) | Optional Bluetooth permission; enabled inside `Extero.app` bundle only |

Missing permissions, disconnected peripherals, and headless CI runners degrade cleanly with honest `probeHealths` reporting.

## Four Primitives

- **Signal** (`SignalSample`) — normalized 1 Hz snapshot from available probes.
- **State** (`DesktopState`) — factual `presence` (`active`, `idle`, `away`, `carrying`), `audioMode` (`none`, `playback`, `micInput`, `duplex`), `posture`, `place`, process-level audio clients, and raw sensor readings.
- **Segment** (`TimelineSegment`) — contiguous intervals written to `~/.extero/days/YYYY-MM-DD.jsonl`.
- **Event** (`StateEvent`) — transitions emitted by editable `EventRule` definitions in `~/.extero/events.json` (starter defaults hold no special privilege over agent- or user-authored rules).

## Install

### Download Release (macOS Apple Silicon)

Download `Extero-0.1.0-macos-arm64.zip` from [GitHub Releases](https://github.com/williamfzc/extero/releases/latest), unzip, move `Extero.app` to `/Applications`, and run:

```sh
# Remove Gatekeeper quarantine attribute (ad-hoc signed build)
xattr -dr com.apple.quarantine /Applications/Extero.app

# Expose the bundled CLI on your PATH
mkdir -p ~/.local/bin
ln -sf /Applications/Extero.app/Contents/MacOS/extero ~/.local/bin/extero

open /Applications/Extero.app
```

### Build from Source

Requires macOS 14+ and Swift 6 (Xcode 16+):

```sh
git clone https://github.com/williamfzc/extero.git
cd extero
make check   # Swift tests, build, and 300-line file budget check
make app     # Builds and ad-hoc signs dist/Extero.app (menu bar app + bundled CLI)
```

## Connect to AI Agents (MCP)

Extero ships a newline-delimited JSON-RPC 2.0 stdio **MCP server** (`extero mcp`). Add it to Claude Desktop, Claude Code, Cursor, or any MCP-compatible client:

```json
{
  "mcpServers": {
    "extero": {
      "command": "/Applications/Extero.app/Contents/MacOS/extero",
      "args": ["mcp"]
    }
  }
}
```

### MCP Tools

| Tool | Description |
| :--- | :--- |
| `extero_get_state` | Latest factual `DesktopState` snapshot |
| `extero_get_timeline` | Merged `TimelineSegment`s and `StateEvent`s for a date (optional `app` filter) |
| `extero_get_summary` | Single-day `DaySummary` or multi-day `RangeSummary` (`days` or `startDate`/`endDate`) |
| `extero_list_events` | Recent recorded `StateEvent`s for a date |
| `extero_list_event_rules` | List all `EventRule`s configured in `events.json` |
| `extero_set_event_rule` | Create or update an `EventRule` (conditions, `edge`, `holdSeconds`, `record`, optional `command`) |
| `extero_delete_event_rule` | Delete an `EventRule` by ID |

## Editable Event Rules (`events.json`)

There are no privileged built-in events. On first launch, Extero seeds 5 ordinary starter rules (`userLeft`, `userReturned`, `carryingStarted`, `duplexAudioStarted`, `duplexAudioEnded`) into `~/.extero/events.json`. You or an AI agent can modify, extend, or clear them freely — Extero hot-reloads changes automatically:

```json
{
  "id": "slouching",
  "label": "Looking down",
  "edge": "enter",
  "when": { "posture": "lookingDown" },
  "holdSeconds": 30,
  "record": true,
  "command": "osascript -e 'display notification \"Posture check\" with title \"Extero\"'"
}
```

Rules with `command` receive an `EventPayload` JSON document on `stdin` and run serially on a utility queue (15s timeout). Set `"allowHooks": false` in `~/.extero/config.json` to disable shell command execution while still allowing pure event rules.

## CLI Quick Start

```sh
# Probe available hardware and OS sensors
extero probe
extero probe --json

# Run the headless 1 Hz sensing daemon (run either Extero.app or `extero run`)
extero run

# Inspect current state, timeline, or multi-day summary
extero status
extero timeline --date 2026-12-23 --app Xcode
extero summary --days 7

# Manage unified event rules
extero events list
extero events set '{"id":"darkRoom","when":{"ambientLight":{"lt":15}},"holdSeconds":60}'
extero events delete darkRoom
extero events reset
```

Bare CLI invocations safely skip `CMHeadphoneMotionManager` and `CBCentralManager` when `Info.plist` usage descriptions are absent, preventing macOS TCC aborts. Run `Extero.app` to enable AirPods head posture and BLE proximity tracking.

## Storage

All data stays local under `~/.extero` (override via `EXTERO_HOME`):
- `state.json` — latest factual `DesktopState` (atomic write).
- `days/YYYY-MM-DD.jsonl` — append-only segments and recorded events.
- `events.json` — unified `EventRule` definitions (hot-reloaded on stat change).
- `config.json` — optional `sampleIntervalSeconds`, `trackedBluetoothName`, `bleAwayRSSIThreshold`, and `allowHooks` (default `true`).

## Docs

- [Architecture](docs/architecture.md)
- [Design contract](DESIGN.md)
- [Engineering rules](AGENTS.md)

## License

[MIT](LICENSE)

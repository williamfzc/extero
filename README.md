<div align="center">
  <h1>Extero</h1>
  <p><strong>Local-first physical sensing layer for macOS and AI agents.</strong></p>
</div>

Extero turns the sensors already around your desk — Mac workspace, input cadence, process-level CoreAudio state, Apple Silicon SPU (`las` / `imu` / `als`), AirPods head posture, and BLE proximity — into objective, structured context for you and your AI agents.

No camera. No microphone recording. No keystroke content. Zero third-party dependencies.

## Four Primitives

- **Signal** (`SignalSample`) — normalized 1 Hz reading from whichever probes are currently available.
- **State** (`DesktopState`) — factual `presence` (`active`, `idle`, `away`, `carrying`), `audioMode` (`none`, `playback`, `micInput`, `duplex`), `posture`, `place`, process-level audio clients, and raw sensor readings.
- **Segment** (`TimelineSegment`) — contiguous intervals written to `~/.extero/days/YYYY-MM-DD.jsonl`.
- **Event** (`StateEvent`) — transitions emitted by user- or agent-editable `EventRule` definitions in `~/.extero/events.json` (starter defaults are ordinary rules with no special privilege).

## Quick Start

```sh
# Build and run tests + line budget check
make check

# Probe available sensors on this Mac
swift run extero probe
swift run extero probe --json

# Run the headless 1 Hz sensing daemon
swift run extero run

# Inspect current state, timeline, or daily summary
swift run extero status
swift run extero timeline
swift run extero summary

# Run as a stdio MCP server for AI agents
swift run extero mcp

# Build and ad-hoc sign dist/Extero.app (menu bar app + bundled CLI)
make app
```

## Storage & Privacy

Data lives locally under `~/.extero` (override via `EXTERO_HOME`):
- `state.json` — latest factual `DesktopState` (atomic replace).
- `days/YYYY-MM-DD.jsonl` — append-only segments and events.
- `events.json` — editable `EventRule` list (`id`, `label`, `edge`, `when`/`watch`, `holdSeconds`, `record`, `command`), seeded with 5 starter defaults on first run and hot-reloaded on change; rules with `command` receive `EventPayload` JSON on stdin.
- `config.json` — optional `trackedBluetoothName`, `bleAwayRSSIThreshold`, `sampleIntervalSeconds`, and `allowHooks` (default `true`, gates rule `command` execution).

Bare CLI invocations safely skip `CMHeadphoneMotionManager` and `CBCentralManager` when `Info.plist` usage descriptions are absent, preventing macOS TCC aborts. Run `dist/Extero.app` to enable AirPods head posture and BLE proximity tracking.

## Docs

- [Architecture](docs/architecture.md)
- [Design contract](DESIGN.md)
- [Engineering rules](AGENTS.md)

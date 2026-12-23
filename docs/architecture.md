# Extero Architecture

Extero is a local-first physical sensing layer for macOS and AI agents. It records verifiable OS and hardware facts with raw evidence rather than speculative cognitive labels, leaving higher-level attribution to AI agents that hold task and calendar context.

## Data Flow

```text
Probes (ExteroSensors)
  Workspace · Input · Audio (device + process-level) · SPU (LID/IMU/ALS) · AirPods Motion · BLE Proximity
        │
        ▼  SignalSample (1 Hz, normalized, optional per probe)
StateFusionEngine (ExteroCore — pure Swift, deterministic, zero OS imports)
        │
        ├── DesktopState        (factual state + raw sensor/audio evidence + activeProbes)
        └── TimelineSegment     (merged contiguous intervals)
        │
        ▼
EventEngine (ExteroCore — 100% driven by events.json, zero privileged built-ins)
        ├── [StateEvent]        (emitted when rule.record is true)
        └── EventPayload        (passed on stdin when rule.command is set)
        │
        ▼
TimelineStore (~/.extero, overridable via EXTERO_HOME)
        ├── state.json          (atomic write via rename)
        ├── days/YYYY-MM-DD.jsonl (append-only DayRecord log)
        ├── events.json         (unified EventRules, seeded on first run, hot-reloaded)
        └── config.json         (optional thresholds, BLE target, allowHooks)
        │
        ▼
Outside Faces
  ├── extero CLI / daemon (Sources/ExteroCLI)
  ├── extero mcp          (JSON-RPC 2.0 stdio MCP server)
  └── Extero.app          (Sources/ExteroApp minimalist menu bar UI)
```

## Graceful Degradation & Evidence Model

Devices and permissions are not always present together. `StateFusionEngine` never requires all probes and never emits a synthetic confidence score:
- `activeProbes` and `probeHealths` honestly report which sensors are `active`, `idle`, `permissionRequired`, or `unavailable`.
- Process-level CoreAudio (`kAudioHardwarePropertyProcessObjectList`) reports exact `micClients` and `audioOutputClients` bundle IDs so upstream agents can distinguish voice input (e.g., an IME) from duplex audio calls.
- `DesktopState` preserves `idleSeconds`, `screenLocked`, `displayCount`, `onACPower`, `lidAngleDeg`, `ambientLight`, `imuVibrationRMS`, `bleRSSI`, and optional input cadence.

## Storage Contract (`$EXTERO_HOME`, default `~/.extero`)

- `state.json`: latest `DesktopState` JSON, atomically replaced on each tick.
- `days/YYYY-MM-DD.jsonl`: newline-delimited JSON objects with `"type": "segment"` or `"type": "event"`.
- `events.json`: unified `[EventRule]` entries (`id`, `label`, `edge`, `when`/`watch`, `holdSeconds`, `record`, `command`). Starter defaults are seeded once on first run if missing and hold no special privilege over agent- or user-authored rules; hot-reloaded on file stat change.
- `config.json`: optional `ExteroConfig` (`sampleIntervalSeconds`, `trackedBluetoothName`, `bleAwayRSSIThreshold`, `allowHooks` defaulting to `true` and gating `command` execution only).

## Privacy Boundaries

- **Zero camera capture** (no green LED).
- **Zero microphone recording** (queries CoreAudio running state and client process metadata only; no orange LED).
- **Zero keystroke content logging** (counts rate, backspace ratio, and app switches only).
- **100% local-first** (no network calls unless a user/agent-registered hook command explicitly makes them).
- **Bundle-safe TCC checks**: `CMHeadphoneMotionManager` and `CBCentralManager` only start when the running process has the required `Info.plist` usage description key.

## MCP Server (`extero mcp`)

Newline-delimited JSON-RPC 2.0 over stdio (negotiates `2024-11-05`, `2025-03-26`, or `2025-06-18`). Diagnostics go strictly to `stderr`.

Example configuration:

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

Tools:
- `extero_get_state` — returns latest factual `DesktopState`.
- `extero_get_timeline` (`date?: YYYY-MM-DD`, `app?: String`) — returns merged `TimelineSegment`s and `StateEvent`s.
- `extero_get_summary` (`date?: YYYY-MM-DD`, `days?: 1-90`, `startDate?`, `endDate?`) — returns `DaySummary` or multi-day `RangeSummary`.
- `extero_list_events` (`date?: YYYY-MM-DD`, `limit?: Int`) — returns recent `StateEvent`s.
- `extero_list_event_rules` — lists all configured `EventRule`s in `events.json`.
- `extero_set_event_rule` (`id`, `label?`, `edge?`, `when?`, `watch?`, `holdSeconds?`, `record?`, `command?`) — creates or updates an `EventRule`; rules with `command` receive `EventPayload` JSON on stdin.
- `extero_delete_event_rule` (`id: String`) — deletes an `EventRule` by ID.

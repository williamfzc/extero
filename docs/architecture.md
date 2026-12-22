# Extero Architecture

Extero is a local-first physical sensing layer for macOS and AI agents.

## Data Flow

```text
Probes (ExteroSensors)
  Workspace · Input · Audio · SPU (LID/IMU/ALS) · AirPods Motion · BLE Proximity
        │
        ▼  SignalSample (1 Hz, normalized, optional per probe)
StateFusionEngine (ExteroCore — pure Swift, deterministic, zero OS imports)
        │
        ├── DesktopState        (latest fused snapshot + confidence)
        ├── [StateEvent]        (verified transitions with hysteresis)
        └── TimelineSegment     (merged contiguous intervals)
        │
        ▼
TimelineStore (~/.extero, overridable via EXTERO_HOME)
        ├── state.json          (atomic write via rename)
        ├── days/YYYY-MM-DD.jsonl (append-only DayRecord log)
        └── config.json         (optional thresholds, BLE target, webhook)
        │
        ▼
Outside Faces
  ├── extero CLI / daemon (Sources/ExteroCLI)
  ├── extero mcp          (JSON-RPC 2.0 stdio MCP server)
  └── Extero.app          (Sources/ExteroApp minimalist menu bar UI)
```

## Graceful Degradation & Confidence Model

Devices are not always present together. `StateFusionEngine` never requires all probes:

| Active probe group | Confidence contribution |
| :--- | :--- |
| Base Mac (`workspace` / `input`) | `0.45` |
| Audio state (`audio`) | `+0.10` |
| Physical sensors (`imu` or `lid`) | `+0.15` |
| AirPods head posture (`airpods`) | `+0.15` |
| Phone/Watch proximity (`ble`) | `+0.15` |

Capped at `1.0`. Missing probes or denied permissions degrade confidence honestly without crashing.

## Storage Contract (`$EXTERO_HOME`, default `~/.extero`)

- `state.json`: latest `DesktopState` JSON, atomically replaced on each tick.
- `days/YYYY-MM-DD.jsonl`: newline-delimited JSON objects with `"type": "segment"` or `"type": "event"`.
- `config.json`: optional `ExteroConfig`:
  - `sampleIntervalSeconds` (default `1.0`)
  - `trackedBluetoothName` (optional substring match for BLE RSSI)
  - `bleAwayRSSIThreshold` (default `-80`)
  - `webhookCommand` (optional shell command invoked with event JSON on stdin)

## Privacy Boundaries

- **Zero camera capture** (no green LED).
- **Zero microphone recording** (queries CoreAudio running state only; no orange LED).
- **Zero keystroke content logging** (counts rate, backspace ratio, and app switches only).
- **100% local-first** (no network calls, no cloud telemetry).
- **Bundle-safe TCC checks**: `CMHeadphoneMotionManager` and `CBCentralManager` only start when the running process has the required `Info.plist` usage description key.

## MCP Server (`extero mcp`)

Newline-delimited JSON-RPC 2.0 over stdio (`protocolVersion: 2024-11-05`). Diagnostics go strictly to `stderr`.

Tools:
- `extero_get_state` — returns latest `DesktopState`.
- `extero_get_timeline` (`date?: YYYY-MM-DD`) — returns merged `TimelineSegment`s and `StateEvent`s.
- `extero_get_summary` (`date?: YYYY-MM-DD`) — returns aggregated `DaySummary`.
- `extero_list_events` (`date?: YYYY-MM-DD`, `limit?: Int`) — returns recent `StateEvent`s.

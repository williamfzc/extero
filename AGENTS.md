# AGENTS.md

Before you write a single line in Extero, read this.
Everything here is in English: code, identifiers, comments, commits, and docs.

## Before you act

Add nothing that is not needed now.
Concept count and module count are budgets, not growth metrics.

Extero has four domain primitives:
- **Signal**: a normalized point-in-time snapshot from available probes (`SignalSample`).
- **State**: the factual desktop presence, audio mode, posture, place, and sensor evidence (`DesktopState`).
- **Segment**: a contiguous interval of settled state (`TimelineSegment`).
- **Event**: a verified physical/system state transition (`StateEvent`).

A new need extends one of these four or projects a view over them (such as `DaySummary`);
it does not introduce a fifth noun without replacing an existing one.

## While you write

1. Every source file opens with a short 2-line header: what it is, and where it stands.
2. Keep production Swift files concise (`<= 300` lines, enforced by `make line-budget`).
3. Dependencies move strictly in one direction:
   `ExteroCore` (pure Swift) <- `ExteroSensors` (OS/hardware probes) <- `ExteroCLI` / `ExteroApp` (Outside faces).
4. `ExteroCore` imports only `Foundation`. Hardware, UI, and TCC-sensitive APIs never leak inward.
5. Prefer zero third-party dependencies. Use native Swift and Apple frameworks.
6. Graceful degradation is mandatory: missing permissions, disconnected peripherals, or headless CI runners must report honest `ProbeHealth` and never crash or abort.
7. Privacy is non-negotiable: no camera capture, no microphone recording, no keystroke character logging.
8. Follow Angular Conventional Commits (`feat:`, `fix:`, `docs:`, `chore:`, `test:`).

## Verification

Before closing a change, run `make check` and verify behavior at the boundary you changed.

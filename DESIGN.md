# DESIGN.md

Visual and layout contract for `ExteroApp`, Extero's minimalist macOS menu bar UI.
Token values live in `Sources/ExteroApp/Theme.swift`, aligned with Tearoom's monochrome neutral grammar.

## Aesthetic Thesis

Calm, high-signal, low-noise instrument built on the **95% neutral / 5% micro-accent** principle.
Both dark and light appearances pair flat monochrome surfaces with `1px` hairlines, crisp typography, and tabular numerals over decorative chrome.

## Palette Semantics (Tearoom Tokens)

| Token | Dark | Light | Purpose |
| :--- | :--- | :--- | :--- |
| `bg` | `#191919` | `#FFFFFF` | Primary popover canvas |
| `railBg` | `#141414` | `#F7F7F7` | Recessed header/footer strips |
| `surface` | `#242424` | `#FFFFFF` | Subtle active tracks |
| `surfaceSubtle` | `#2C2C2C` | `#F0F0F0` | Minimal bars and hairline pills |
| `awayBar` | `#3D3D3D` | `#D4D4D4` | Away/carrying timeline and chart bars distinct from `muted` and `surfaceSubtle` |
| `ink` | `#EBEBEB` | `#262626` | Primary titles, labels, active bar segments |
| `muted` | `#9B9B9B` | `#6B6B6B` | Secondary labels and timestamps |
| `faint` | `#6F6F6F` | `#919191` | Quietest metadata |
| `border` | `white 8%` | `black 8%` | `1px` structural hairlines |
| `accent` | `#78A860` | `#4D7C3D` | Restrained micro-accent (active / brand) |
| `warn` | `#E2A93B` | `#B4690E` | Strictly reserved for attention (permission needed) |

## Guardrails

1. **Rest state is silent:** inactive probes, zero counters, and idle metadata render nothing.
2. **One fact, one place:** show state label, elapsed duration, and active context once.
3. **Tabular numerals:** use `.monospacedDigit()` on elapsed timers, durations, counts, and timestamps so columns never jitter.
4. **No decorative gradients, drop-shadow cards, or rainbow badges.**
5. **Surface width:** locked at `320px` with `16px` horizontal padding and shared vertical alignment axes.
6. **Direct, quiet actions:** footer actions (`Copy JSON`, `Open ~/.extero`, `Quit`) stay borderless ghost buttons until hover.

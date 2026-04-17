# NetMon

A tiny macOS menu bar app that tells you when your **WAN** actually drops — not just when WiFi does.

Built for the situation where you're on an airplane (or a hotel / conference / captive portal) and the local WiFi stays rock solid while the satellite uplink keeps flapping. `NWPathMonitor` can't see that. NetMon can, because it actively probes real endpoints on the open internet every few seconds.

## What it looks like

In the menu bar: a WiFi glyph (green / yellow / red) plus the current median probe latency, e.g. `📶 74ms`. Click it for the full popover:

- **Local link** — interface type, SSID, RSSI, link rate
- **WAN probes** — per-target status, 60-second sparkline, success rate
- **Recent transitions** — a rolling log of up / degraded / down flips
- **Probe now** + **Quit**

When the WAN goes down (or comes back), macOS fires a notification. If notifications aren't authorized, it falls back to a system beep on outage.

## How it decides WAN is up

NetMon runs three probes in parallel every 5 seconds, each with a 3-second timeout:

| Probe | URL | Role |
|---|---|---|
| Cloudflare | `https://1.1.1.1/` | **Scoring.** IP-only — succeeds even when DNS is broken. |
| Google DNS | `https://dns.google/resolve?name=apple.com&type=A` | **Scoring.** Tests DNS + HTTPS end to end. |
| Apple captive | `http://captive.apple.com/hotspot-detect.html` | **Informational.** In-flight portals (United, GoGo, Viasat) frequently intercept this specific URL even when the real WAN is fine, so it's shown but doesn't affect status. |

A rolling 60-second window per probe feeds the state machine:

- **up** — average success rate ≥ 85% across scoring probes
- **degraded** — 40–85%
- **down** — < 40% (or all scoring probes at ≤ 10%)

Latency shown in the menu bar is the median across all successful scoring probes in the window.

## Why three probes

So you can tell apart the common failure modes:

- **All three fail** → real WAN outage.
- **Apple fails only** → captive portal is intercepting HTTP, WAN is fine.
- **`dns.google` fails but `1.1.1.1` succeeds** → DNS is broken, routing is fine.
- **Everything slow but succeeding** → latency spike, probably sat-link congestion.

## Project layout

```
NetMon/
  project.yml              # XcodeGen spec
  Resources/
    Info.plist             # LSUIElement + location usage (needed for SSID)
    NetMon.entitlements    # network.client; sandbox disabled for CoreWLAN
  Sources/
    NetMonApp.swift        # @main, MenuBarExtra, menu bar label
    AppState.swift         # Wires LinkMonitor + ProbeEngine + Notifier
    ProbeEngine.swift      # The probes, rolling window, state machine
    LinkMonitor.swift      # NWPathMonitor + CoreWLAN (SSID / RSSI / rate)
    Notifier.swift         # UNUserNotificationCenter + beep fallback
    StatusPopover.swift    # Popover UI + per-target sparkline rows
```

## Build and run

Requires Xcode 16+ and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
cd NetMon
xcodegen
xcodebuild -project NetMon.xcodeproj -scheme NetMon \
  -configuration Debug -destination 'generic/platform=macOS' \
  -derivedDataPath build build
open build/Build/Products/Debug/NetMon.app
```

On first launch:

- **Notifications** — approve the prompt so you get alerted on outages.
- **Location** — grant in System Settings → Privacy to reveal the SSID. (macOS requires this for any app to read the Wi-Fi network name.)

## Customizing

Edit `ProbeTarget.defaults` in `Sources/ProbeEngine.swift`. Each target has:

```swift
ProbeTarget(
    id: "my-probe",
    displayName: "My endpoint",
    url: URL(string: "https://example.com/health")!,
    expectedBodyContains: "ok",     // optional substring check
    informational: false            // true = show but don't score
)
```

Cadence, timeout, and window size are constants at the top of `ProbeEngine`.

## Known caveats

- SSID is `nil` until you grant Location permission — that's a macOS requirement, not a NetMon bug.
- The status derivation uses a 60s window, so a single dropped probe won't immediately flip the light red; this is intentional to avoid menu-bar flicker on lossy links.
- Apple-captive will often read as failing on in-flight WiFi even when the plane's uplink is fine. That's why it's `informational`.

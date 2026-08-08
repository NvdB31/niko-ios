# Niko Home Control iOS App — Build Plan

An iOS app to control the lights of a Niko Home Control (NHC) installation, with Home Screen
and Lock Screen widgets for quickly toggling lights.

---

## 1. How the Niko Home Control API works (research summary)

Source: official *Hobby API – Technical documentation* (Niko, 2025),
https://mynikohomecontrol.niko.eu/content/hobbyapi/documentation.pdf

### Which generation of NHC?

| | Niko Home Control I | Niko Home Control II (Connected Controller / Wireless Smart Hub) |
|---|---|---|
| Protocol | Plain TCP + JSON, port **8000** | **MQTT over TLS, port 8884** (the "Hobby API") |
| Auth | none | JWT token (renew yearly) |
| Status | legacy | current, officially documented |

This plan targets **NHC II (Hobby API)**. An NHC I transport can be added later behind the same
protocol abstraction if needed.

### Connection details (Hobby API)

- **Broker**: MQTT broker runs on the Connected Controller / Smart Hub, port **8884**,
  TLS 1.2/1.3. Niko supplies the CA certificate used to verify the broker.
- **Discovery**: the controller announces itself via **DNS-SD (Bonjour)** on the LAN with
  hostname `Niko<last-4-of-MAC>.local` (e.g. `Niko870A.local`).
- **Authentication**: MQTT username + password, where the **password is a JWT token** obtained
  by enabling the *Hobby API* connected service in the mynikohomecontrol account /
  NHC programming software. The token is **valid for 1 year** and must be renewed.
- **Model**: fully event-driven — subscribe to event topics for status; no polling needed.
  Commands are fire-and-forget; status arrives as events.

### Topics and messages we need

| Purpose | Topic | Method |
|---|---|---|
| List all devices | publish `hobby/control/devices/cmd` | `devices.list` |
| Device list response | subscribe `hobby/control/devices/rsp` | `devices.list` |
| Control a device | publish `hobby/control/devices/cmd` | `devices.control` |
| Status change events | subscribe `hobby/control/devices/evt` | `devices.status` |
| Errors | subscribe `hobby/control/devices/err` | — |
| List locations (rooms) | `hobby/control/locations/cmd` / `rsp` | `locations.list` |

Example — turn a dimmer on at 100%:

```json
// publish to hobby/control/devices/cmd
{
  "Method": "devices.control",
  "Params": [{
    "Devices": [{
      "Uuid": "21a967a1-676d-487b-b8d4-9736ef16d450",
      "Properties": [{ "Brightness": "100" }, { "Status": "On" }]
    }]
  }]
}
```

Status updates arrive on `hobby/control/devices/evt` with `"Method": "devices.status"` and the
same `Devices/Properties` shape.

### Device models relevant to lights

- **NHC Relay Action** — `Type: action`, `Model: light | socket | switched-fan | switched-generic`.
  Property: `Status` = `On`/`Off`.
- **NHC Dimmer Action** — `Model: dimmer`. Properties: `Status` (`On`/`Off`) and
  `Brightness` (0–100; note 0 = "no visible light" but not the same as Off).
- Devices carry `Uuid`, `Name`, `Type`, `Model`, and traits `LocationId`/`LocationName`, which
  lets us group lights by room.

We filter the `devices.list` response to `Type == "action"` and `Model` in
`{light, dimmer, socket, switched-generic}` (sockets/generic optional, user-toggleable).

---

## 2. Product scope

**v1 (MVP)**
1. Onboarding: discover controller on the LAN (Bonjour) or manual host entry; paste/enter the
   Hobby API JWT token; validate by connecting and running `devices.list`.
2. Lights list grouped by room (location), live status, tap to toggle, slider for dimmers.
3. Home Screen widget: grid of user-chosen lights with interactive toggle buttons (iOS 17+
   interactive widgets).
4. Lock Screen widgets: circular/rectangular accessory widgets bound to a chosen light or
   an "all off" scene-style action.
5. Token-expiry awareness (JWT `exp` claim → warn before the yearly expiry).

**Later**
- Control Center controls & Action button (iOS 18 `ControlWidget`).
- Siri / Shortcuts phrases ("Turn off the kitchen") via the same App Intents.
- Other device types (covers, fans, thermostats), NHC I support, energy data via the
  controller's REST measurement API.

**Constraint to surface in the UI**: the Hobby API is LAN-local. Widgets and the app only work
while the phone is on the home Wi-Fi (or via the user's own VPN into the home network).

---

## 3. Architecture

```
NikoHomeControl.xcodeproj
├── App/                    # SwiftUI app target
│   ├── Onboarding/         # discovery, token entry, validation
│   ├── Lights/             # room-grouped list, toggles, dimmer sliders
│   └── Settings/           # controller info, token renewal, widget device visibility
├── NHCKit/                 # Swift Package — all shared logic (no UI)
│   ├── Transport/          # MQTT session (CocoaMQTT or mqtt-nio), TLS, reconnect
│   ├── Protocol/           # Codable message types: devices.list/control/status, errors
│   ├── Models/             # NHCDevice, NHCLight (relay|dimmer), NHCLocation
│   ├── Store/              # device cache + config in App Group container
│   └── Discovery/          # NWBrowser Bonjour discovery of Niko****.local
├── Widgets/                # WidgetKit extension
│   ├── LightsWidget        # Home Screen grid (systemSmall/Medium), interactive Buttons
│   ├── AccessoryWidgets    # Lock Screen circular/rectangular
│   └── Intents/            # ToggleLightIntent, SetLightIntent (AppIntents)
└── Tests/                  # NHCKit unit tests (protocol encode/decode, store)
```

Key decisions:

- **NHCKit as a shared package** so the app and the widget/intent extension use identical
  connection, protocol, and cache code.
- **MQTT client**: `CocoaMQTT` (mature, TLS support) — wrapped behind an `NHCTransport`
  protocol so it can be swapped (and so NHC I TCP could slot in later).
- **TLS**: pin/trust the Niko-provided CA; fall back to user-approved trust-on-first-use of the
  controller's certificate if the CA bundle route proves brittle across firmware versions.
- **App Group** (`group.<bundle-id>`): stores controller host, device snapshot (uuids, names,
  rooms, last-known state) and widget configuration. **JWT goes in a shared-access-group
  Keychain item**, never in UserDefaults.
- **State flow in-app**: connect once, `devices.list` on connect, then apply `devices.status`
  events to an observable store → SwiftUI updates live. Persist snapshot to the App Group on
  every change so widgets render fresh state.

### How widgets control lights (the tricky part)

Widgets can't hold a persistent MQTT connection. Instead:

1. Widget buttons use **`AppIntent`** (iOS 17 interactive widgets / iOS 16+ Lock Screen via
   `widgetURL` fallback for display-only accessories).
2. The intent's `perform()` runs in the extension: open a short-lived MQTT session
   (connect → auth → publish `devices.control` → await matching `devices.status` event or
   ~5 s timeout → disconnect), update the App Group snapshot, then
   `WidgetCenter.reloadTimelines`.
3. Optimistically flip the widget's shown state immediately; reconcile with the status event.
4. Off Wi-Fi / timeout → widget shows an "unreachable" state instead of silently failing.

Lock Screen: `accessoryCircular` (one light, tap = toggle via the same intent) and
`accessoryRectangular` (light name + state + toggle). Widget configuration uses
`WidgetConfigurationIntent` with a dynamic `AppEntity` query over the cached device list, so
the user picks which light(s) each widget controls.

### Required entitlements / Info.plist

- App Groups + Keychain Sharing (app ↔ extension).
- `NSLocalNetworkUsageDescription` + `NSBonjourServices` (for DNS-SD discovery) — iOS local
  network privacy prompt.
- Widget extension needs the same local-network usage description.

---

## 4. Build phases

**Phase 1 — NHCKit core (no UI)**
- Codable protocol layer for `devices.list`, `devices.control`, `devices.status`, errors;
  unit tests against payload fixtures from the official docs.
- MQTT transport: TLS connect to `host:8884`, JWT auth, topic subscribe/publish, auto-reconnect
  with backoff.
- Bonjour discovery + manual host entry model; JWT parsing for expiry.

**Phase 2 — App MVP**
- Onboarding flow (discover → token → validate → save).
- Lights screen: rooms, toggles, dimmer sliders, live event-driven updates, connection banner.
- Settings: token status/renewal instructions, choose which models count as "lights".

**Phase 3 — Widgets**
- App Group snapshot store + `ToggleLightIntent` / `AllLightsOffIntent`.
- Home Screen small/medium interactive widgets; Lock Screen accessory widgets.
- Configuration intents with device picker; unreachable/expired-token widget states.

**Phase 4 — Polish**
- Haptics, error surfaces, token-expiry local notification (30 days ahead), app icon,
  TestFlight. Optional: Control Center controls, Siri phrases.

**Testing without hardware**: run a local Mosquitto broker with TLS on 8884 and a small
simulator script that answers `devices.list` and echoes `devices.status` on control commands —
lets us develop and CI-test the full stack before pointing at the real controller.

---

## 5. What you (the user) need to do once

1. In the Niko Home Control programming software / mynikohomecontrol account, enable the
   **Hobby API** connected service to obtain the username + JWT token (controller must be
   online the first time the token is used).
2. Paste the token into the app during onboarding; renew yearly (the app will remind you).

## Sources

- [Hobby API – Technical documentation (official PDF)](https://mynikohomecontrol.niko.eu/content/hobbyapi/documentation.pdf)
- [Niko Home Control API overview](https://www.niko.eu/en/our-products/home-automation/hobby-api)
- [openHAB Niko Home Control binding](https://www.openhab.org/addons/bindings/nikohomecontrol/) (NHC I port 8000 / NHC II port 8884 details)
- [nhc2-hobby-api reference implementation](https://github.com/homebridge-nhc2/nhc2-hobby-api)

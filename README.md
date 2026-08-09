# Niko Lights

An iOS app that controls the lights of a **Niko Home Control II** installation over the
official [Hobby API](https://mynikohomecontrol.niko.eu/content/hobbyapi/documentation.pdf)
(MQTT over TLS, local network), with **interactive Home Screen and Lock Screen widgets**
for toggling lights.

See [PLAN.md](PLAN.md) for the research notes and full design.

## Layout

| Path | What |
|---|---|
| `NHCKit/` | Swift package: Hobby API protocol layer, self-contained MQTT 3.1.1 client (NWConnection + TLS), controller session actor, App Group/Keychain store. The protocol + packet layers are platform-independent and unit-tested (`swift test` runs on macOS and Linux). |
| `App/` | SwiftUI app: onboarding (host + Hobby API token), room-grouped lights list with toggles and dimmer sliders, settings (token expiry, widget light picker). |
| `Widgets/` | WidgetKit extension: interactive Home Screen grid widget, configurable Lock Screen toggle widget, `ToggleLightIntent`/`AllLightsOffIntent` (also usable from Shortcuts/Siri). |
| `Tools/simulator/` | Local Hobby API simulator (Mosquitto + Python) so you can develop without touching the real controller. |
| `project.yml` | [XcodeGen](https://github.com/yonaskolb/XcodeGen) definition for the Xcode project. |

## Building

The Xcode project is checked in — just open it:

```sh
open NikoLights.xcodeproj
```

(If you change `project.yml` — targets, files outside the existing folders, settings —
regenerate with `brew install xcodegen && xcodegen generate`.)

Then in Xcode, with your own team selected for signing:

1. Both targets use App Group `group.com.nvdb.nikolights` and a shared Keychain group —
   change the bundle-ID prefix in `project.yml`, `App/*.entitlements`,
   `Widgets/*.entitlements`, and `NHCSharedStore.appGroupID` if you use a different one.
2. Build & run the **NikoLights** scheme on your iPhone.

Unit tests: `swift test` (no Xcode needed).

## Connecting to your installation

1. In your [mynikohomecontrol](https://mynikohomecontrol.niko.eu) account, enable the
   **Hobby API** connected service. You receive a username (`hobby`) and a **JWT token**,
   valid for one year. The controller must be online the first time the token is used.
2. In the app's onboarding screen, enter the controller host — `Niko<last 4 of MAC>.local`
   (printed on the controller) or its IP — and paste the token.
3. The app verifies the connection by loading the device list, pins the controller's TLS
   certificate (trust-on-first-use), and stores the token in the Keychain.

Widgets: add the **Lights** widget to your Home Screen (pick which lights it shows under
Settings → Widget lights) and the **Light Toggle** widget to your Lock Screen (long-press
the widget to choose its light).

**Note:** the Hobby API is local-network-only. The app and widgets work when your phone is
on your home Wi-Fi (or connected to your home network over your own VPN).

## Developing against the simulator

```sh
cd Tools/simulator
./make-certs.sh
mosquitto -c mosquitto.conf     # broker on :8884 with TLS
pip3 install paho-mqtt
./simulator.py                  # emulates devices.list / devices.control / devices.status
```

Onboard the app (simulator or device on the same network) with your Mac's LAN IP as host
and `test-token` as token.

# Mousely

Control your Windows PC from your Android phone: a multi-touch trackpad with
real gestures when you are sitting down, and presentation controls when you
stand up.

Two apps talk to each other over your own Wi-Fi. Nothing leaves your network,
there is no account, no cloud and no dongle — and nobody but a phone you
paired yourself can connect.

```
┌─────────────────┐       UDP beacon :47654 (hint only)     ┌──────────────────┐
│  Mousely        │ ◀──────────── discovery ──────────────  │  Mousely Host    │
│  (Android)      │                                         │  (Windows)       │
│                 │ ──── TLS WebSocket :47655, pinned ────▶ │                  │
│  gesture engine │      certificate, bearer token          │  SendInput       │
│  presenter      │                                         │  Core Audio      │
└─────────────────┘                                         └──────────────────┘
```

> Mousely is a personal project, shared as open source. It is not on any app
> store; you build and install it yourself.

## What it does

**Trackpad** — feels like a laptop's precision touchpad
| Gesture | Does |
|---|---|
| One finger | Move the pointer, with speed-based acceleration |
| Tap · two-finger tap · three-finger tap | Left · right · middle click (double and triple taps work) |
| Rest a finger until it buzzes, then move | Drag. Optional drag lock and three-finger drag |
| Two fingers | Scroll on both axes, with axis lock and momentum (touch to stop) |
| Pinch | Zoom (Ctrl + wheel) |
| Three fingers up · down | Task view · show desktop |
| Three fingers sideways | App switcher — keep sliding to pick a window, lift to switch |
| Four fingers sideways | Previous / next virtual desktop |
| Four-finger tap | Notification centre |
| Two fingers from the edge (optional) | Back / forward |

Every multi-finger gesture can be remapped in Settings. Palms and resting
thumbs are ignored, the pointer never moves when you only meant to tap, and the
wobble of lifting a finger is filtered out. An animated guide shows each
gesture the first time you open the trackpad.

**Presentation** — next / previous, start and end the show with a talk clock,
blank to black or white, an on-screen pointer (laser dot, ring or spotlight)
steered from the phone, exact volume and mute, quiet mode for Windows
notifications, and media controls.

**Typing** — a keyboard sheet that mirrors what you type, including
autocorrect and edits in the middle, plus Enter, Tab, Esc, arrows and the rest.
Click a text field on the PC and the keyboard comes up by itself.

**Everywhere** — portrait, landscape and tablet layouts; live latency; automatic
reconnection that follows the PC to a new IP address; haptics throughout.

## Security model

An app that can move your mouse and type is, in effect, remote control of your
PC. Mousely is built so that only phones you paired can do anything:

- **Pairing is off unless you open it.** In Mousely Host, *Pair a phone* opens
  a two-minute window, then it closes by itself. Outside that window the
  pairing endpoint does not exist.
- **Pairing proves both sides.** The QR code carries the PC's certificate
  fingerprint and a 128-bit one-time secret. The typed fallback is a ten-digit
  code whose last four digits are derived from the PC's certificate, so the
  phone detects a machine in the middle before it sends anything; the PC then
  asks you to click *Allow*. Five wrong attempts — across all connections —
  close the window.
- **Everything is encrypted, and the phone pins the PC.** All traffic is TLS.
  The phone remembers the certificate it paired with and refuses any other,
  so a fake discovery beacon or a hostile access point gets nothing — not
  even the phone's credentials.
- **No token, no channel.** The control channel checks the phone's token on the
  HTTP upgrade itself; without a valid one there is no WebSocket to send frames
  down. Tokens are single-use (a new one is issued every session), lapse after
  90 days unused, and are stored on the phone in the Android Keystore.
- **Small surface.** Only private addresses on real network adapters are
  listened on — not VPN or virtual adapters, and not on networks Windows calls
  *Public* unless you trust that network. Browser requests are refused, so a web
  page on your PC cannot reach the host. Repeated refusals get an address
  blocked for escalating periods. The discovery beacon carries only an id, a
  port and a version.
- **Visible and controllable.** A tray icon shows who is connected, Windows
  notifies you when a phone connects, each phone's abilities (pointer,
  keyboard, presenting, volume) can be switched off, and
  **Ctrl + Alt + Shift + M** disconnects everyone and pauses Mousely from
  anywhere. A local activity log records connections and refusals — never
  anything you type.

**The limit, stated plainly:** a phone you *have* paired can do whatever someone
sitting at your keyboard could do. Pair only your own phone, and use *Forget*
on the PC if you lose it. Mousely Host runs as a normal user, so it cannot
interact with elevated windows, UAC prompts or the lock screen; do not run it
as administrator.

To check a running host from another machine:

```bash
dart run tools/security_check.dart 192.168.1.20
```

## Install

**On the PC:** run `MouselyHostSetup-<version>.exe` (see *Build*). It installs
Mousely Host, adds one Windows Firewall rule that lets the host accept
connections on **private** networks only, and can start Mousely with Windows,
quietly in the tray. Uninstalling removes the rule, the startup entry and the
pairing data.

If your home Wi-Fi is set to *Public* in Windows, Mousely will not listen on
it. Either set it to *Private* (Settings › Network & internet › Wi-Fi ›
your network) or press **Trust** next to it under *Networks* in Mousely Host.

**On the phone:** install the APK that matches your phone (almost always
`app-arm64-v8a-release.apk`). Open Mousely, press *Pair a phone* on the PC and
scan the code.

## Build

Requires Flutter 3.44+ with the Windows desktop and Android toolchains.

```bash
powershell -ExecutionPolicy Bypass -File tools/build_release.ps1
```

That builds the host, the installer (if [Inno Setup 6](https://jrsoftware.org/isinfo.php)
is installed) and per-architecture APKs into `dist/`. Or individually:

```bash
cd host_windows && flutter build windows --release
```

```bash
cd app_android && flutter build apk --release --split-per-abi
```

**Signing the Android app.** Release builds use the key described in
`app_android/android/key.properties` (never committed):

```
storeFile=C:/path/to/mousely-release.jks
storePassword=...
keyAlias=mousely
keyPassword=...
```

Without it they fall back to the debug key, which installs fine but cannot
update an APK signed with your own key. Create a key once with
`keytool -genkey -v -keystore mousely-release.jks -keyalg RSA -keysize 2048 -validity 10000 -alias mousely`
and keep it safe.

**Versioning.** `dart run tools/bump_version.dart 2.1.0` sets the version in
every package and in both apps.

## Test

```bash
cd protocol && dart test
```

```bash
cd ui_kit && flutter test
```

```bash
cd host_windows && flutter test
```

```bash
cd app_android && flutter test
```

The phone's tests include end-to-end runs of its real connection code against
the real host over TLS, every gesture as a scripted touch sequence, and every
screen at four sizes and two text scales. GitHub Actions runs all of it, plus
both release builds and the installer, on every push.

## Project layout

| Directory | What it is |
|---|---|
| `protocol/` | Pure Dart package: messages, the binary motion frame, discovery and pairing codes |
| `ui_kit/` | The design system shared by both apps: tokens, theme, components |
| `host_windows/` | Flutter Windows app — Mousely Host. Native tray, hotkey and network checks live in `windows/runner/native_shell.cpp` |
| `app_android/` | Flutter Android app — Mousely. The gesture engine is `lib/src/gestures/` |
| `installer/` | Inno Setup script for the host |
| `tools/` | Release build, version bump, security check, icon generators |

## Troubleshooting

- **The PC does not appear on the phone.** Both must be on the same Wi-Fi, and
  the network must be *Private* or trusted in Mousely Host (see *Install*).
  Guest networks often block devices from seeing each other; scan the QR code
  instead, which carries the address.
- **"Something at this address is not the PC you paired with."** Mousely Host
  was reinstalled or its data folder was removed, so it has a new identity.
  Forget the PC on the phone and pair again. If you did not reinstall anything,
  treat this as a warning.
- **"No longer recognises this phone."** The phone was forgotten on the PC, or
  was not used for 90 days. Pair again.
- **Nothing happens in some windows.** Mousely runs as a normal user and
  Windows does not let it control elevated (administrator) windows. This is
  intentional.
- **Quiet mode left notifications off.** Mousely puts them back when it exits,
  and again the next time it starts if it was closed unexpectedly.

## Licence

MIT — see [LICENSE](LICENSE).

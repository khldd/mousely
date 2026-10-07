# Mousely

Control your Windows PC from your Android phone: a full multi-touch trackpad
when you're sitting down, and presentation controls when you stand up.

Two apps talk to each other over your own Wi-Fi. Nothing leaves your network,
there is no account, and there is no dongle.

```
┌─────────────────┐         UDP beacon :47654         ┌──────────────────┐
│  Mousely        │ ◀───────── discovery ──────────── │  Mousely Host    │
│  (Android)      │                                   │  (Windows)       │
│                 │ ────────── WebSocket :47655 ─────▶│                  │
│  trackpad       │            control channel        │  SendInput       │
│  presentation   │                                   │  Core Audio      │
└─────────────────┘                                   └──────────────────┘
```

## What it does

**Trackpad**
- One finger drag — move the cursor, with sub-pixel accumulation so slow
  precise movement stays smooth
- One finger tap — left click
- Two finger tap — right click
- Three finger tap — middle click
- Two finger drag — scroll, vertical and horizontal
- Long press then drag, or double-tap then drag — hold the left button down
- Explicit Left / Middle / Right buttons under the pad

**Presentation**
- Next / previous slide, first / last, start show (F5), end show (Esc)
- Blank to black (B) and blank to white (W)
- Digital pointer in three styles — laser dot, ring, and a spotlight that dims
  everything else on screen
- Exact volume control with a real slider, plus mute
- Silence Windows notifications for the length of your talk
- Media play/pause, next, previous

**Typing**
- A keyboard sheet that forwards what you type to the PC as you type it,
  including Enter, Tab, Esc and backspace
- Click a text field on the PC and the keyboard comes up on its own — no second
  tap. Turn it off with *Keyboard on tap* in Settings

**Connection**
- The PC broadcasts itself; the phone lists nearby PCs with no typing
- Pair once with a 6-digit PIN, then reconnect automatically forever after
- Automatic reconnection with backoff if you walk out of range
- Live latency display
- Manual address entry for networks that block broadcast

## Project layout

| Directory | What it is |
|---|---|
| `protocol/` | Pure Dart package: the wire format both sides share |
| `host_windows/` | Flutter Windows desktop app — `Mousely Host` |
| `app_android/` | Flutter Android app — `Mousely` |
| `tools/` | Scripts that draw the launcher artwork |

Putting the protocol in a shared package means a change to a message shape is a
compile error on whichever side forgets to keep up, rather than a runtime
mismatch you discover mid-presentation.

## Requirements

- Flutter 3.44+
- JDK 17 (this project used Temurin 17 at `C:\src\jdk17`)
- Android SDK with platform 36 and build-tools 36
- Visual Studio Build Tools with the Windows SDK, for the desktop build

## Building

No Windows setting has to be changed first. The host deliberately uses **no
Flutter plugins** — `win32`, `ffi` and `crypto` are plain FFI/Dart packages, and
window management is done through `user32` directly in
[`window_control.dart`](host_windows/lib/src/window_control.dart). Any single
plugin would make the build create symlinks, which on Windows requires the user
to turn on Developer Mode first. Avoiding that is why the host resolves
`%APPDATA%` itself instead of using `path_provider`, and manipulates its own
window instead of using `window_manager`.

### The host

```bash
cd host_windows && flutter build windows --release
```

The result is `build/windows/x64/runner/Release/mousely_host.exe`, which you can
run directly or copy anywhere.

### The phone app

```bash
cd app_android && flutter build apk --release
```

The result is `build/app/outputs/flutter-apk/app-release.apk`. Copy it to your
phone and open it, or install over USB with `flutter install`.

### Icons

The launcher artwork is drawn, not hand-edited, so it can be regenerated at any
size. `tools/make_icon.ps1` draws the source images into `app_android/assets/icon/`
and `tools/make_ico.ps1` packs the same artwork into the host's multi-frame
`.ico`. After changing the artwork:

```bash
cd app_android && dart run flutter_launcher_icons
```

One thing worth knowing if you resize the glyph: the adaptive-icon foreground
was sized by compositing it against a circular mask and looking at the result,
not by arithmetic. Reasoning from the documented 16% inset and 66% safe zone
predicted a value that rendered almost touching the mask edge.

### Tests

```bash
cd protocol && dart test
```

```bash
cd host_windows && flutter test
```

## Using it

1. Run **Mousely Host** on the PC. It shows the addresses it is listening on.
2. Open **Mousely** on the phone. Your PC appears under *Nearby PCs*.
3. Tap it. The PC shows a 6-digit PIN; type it on the phone.
4. That's it — the phone remembers the PC and reconnects on its own next time.

### If the PC doesn't appear

- Both devices must be on the same Wi-Fi network. Phones on mobile data cannot
  see the PC.
- Windows Firewall will prompt on first run. Allow Mousely Host on **private**
  networks. If you dismissed that prompt, add the rule manually:

  ```bash
  netsh advfirewall firewall add rule name="Mousely Host" dir=in action=allow program="C:\path\to\mousely_host.exe" enable=yes profile=private
  ```

- Some networks — especially guest and corporate Wi-Fi — block the broadcast
  used for discovery. Use *Enter an address manually* with the address shown in
  the host window.

## How it works

**Input** is synthesised with `SendInput`, which injects at the same level as a
physical mouse or keyboard, so applications cannot tell the difference. Slide
control is just the arrow keys, F5, Esc, B and W — the keystrokes PowerPoint,
Google Slides and most PDF viewers already agree on, which is why it works
everywhere without integration.

**Volume** goes through the Core Audio `IAudioEndpointVolume` interface so the
phone can both set an exact level and display the real one. `package:win32`
doesn't bind that interface, so it is called through its COM vtable directly in
[`volume_controller.dart`](host_windows/lib/src/volume_controller.dart). Every
call is defensive: if Core Audio won't bind, the host falls back to media keys
and volume still works, just in coarse steps.

**Silencing notifications** toggles the per-user notification switches in the
registry. Windows has never exposed a public API for Focus Assist. The original
values are captured on first use and restored when the host exits, so this can
never leave your notifications off for good.

**The digital pointer** stretches the host window over the whole virtual
desktop, makes it click-through and always-on-top, and paints the pointer there.
Flutter on Windows gives an app one window, so it changes costume rather than
opening a second one — which is why the host panel is hidden while the pointer
is on.

**The automatic keyboard** asks two questions after each click. First, is a
Win32 caret blinking? That costs about a millisecond and settles it for every
native application. Only if the answer is no does it fall back to UI Automation,
which is the sole signal that works for Chrome and Electron — the things people
actually type into.

That second query is a cross-process call, and a process that does not answer
makes it sit until COM gives up. Measured here with a fullscreen game focused,
that was **2.6 seconds per call**. Run inline it would have frozen the whole
host after every click, taking cursor movement and scrolling down with it. So it
runs in its own isolate behind a 220 ms budget, and a window that will not
answer simply means the keyboard does not appear by itself. See
[`focus_detector.dart`](host_windows/lib/src/focus_detector.dart).

**Pointer motion** is accumulated on the phone and flushed every 8 ms rather
than sent per touch event, and the host keeps the sub-pixel remainder between
frames. Truncating fractional movement is what makes remote cursors feel sticky
at low speeds; carrying it over is what fixes that.

## Security

- The control channel is bound to the LAN and every command except the handshake
  is refused until the connection is authenticated.
- Pairing issues a 256-bit random bearer token. Only its SHA-256 is stored on
  the PC, so a copy of the host's config file does not let anyone drive it.
- Token comparison is constant-time.
- PINs expire after three minutes and allow five attempts.
- You can revoke any phone from the host panel.

This is a LAN tool and the transport is plain `ws://`. Anyone already on your
network who has a valid token can control the PC. That is the same trust model
as a wireless mouse, and it is why pairing exists — but it is worth knowing
before you run it on untrusted Wi-Fi.

## Known limitations

- **Wi-Fi only; there is no Bluetooth transport.** Mousely advertises "Wi-Fi +
  Bluetooth". Only Wi-Fi is implemented here. Adding BLE would mean running a
  GATT server on Windows through WinRT, which `package:win32` does not usefully
  cover, and the payoff is small: a LAN reaches considerably further than BLE
  and has lower latency, so Wi-Fi is the better link in every room where both
  work. The gap is real, and it matters in exactly one situation — a venue with
  no shared Wi-Fi at all.

- **The host panel is hidden while the digital pointer is on.** Single-window
  tradeoff described above. Turn the pointer off from the phone to get it back.
- **`UAC`-elevated windows ignore synthesised input.** Windows blocks a
  non-elevated process from sending input to an elevated one. Run the host as
  administrator if you need to control an elevated app.
- **Kernel anti-cheat drivers block it entirely.** Riot Vanguard (League of
  Legends, Valorant), EasyAntiCheat and BattlEye exist specifically to stop
  synthetic input, which is exactly what `SendInput` produces. While one of
  those is running, Mousely cannot move the cursor — and neither can any other
  remote-mouse app, including the commercial one. This was observed on this
  machine during development: the cursor tests pass normally and fail while
  Vanguard is active, which is why
  [`input_engine_test.dart`](host_windows/test/input_engine_test.dart) skips
  rather than fails when input is being blocked.
- **Blank-screen buttons track their own state.** The host sends B and W, but
  PowerPoint owns whether the screen is actually blanked, so toggling it from
  the keyboard can leave the phone's highlight out of step.

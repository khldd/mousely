# Changelog

## 2.0.0

Protocol version 2. Phones paired with 1.x must pair once more.

**Security**
- TLS on every connection; the phone pins the PC's certificate at pairing.
- Pairing only while opened on the PC, by QR code or a self-checking typed
  code that needs a click on the PC; attempts limited per pairing window.
- Token checked before the WebSocket opens; single-use tokens that lapse
  after 90 days unused, kept in the Android Keystore.
- Listens only on private addresses of real adapters, not on Public networks
  unless trusted; browser requests refused; escalating blocks for repeat
  offenders; minimal discovery beacon.
- Tray icon, connect notifications, per-phone permissions, pause switch,
  Ctrl+Alt+Shift+M panic hotkey, activity log.

**Gestures**
- New gesture engine: pinch zoom, momentum scrolling with axis lock,
  three- and four-finger swipes (task view, desktop, app switcher, virtual
  desktops), four-finger tap, drag lock, three-finger drag, edge swipe for
  back and forward, palm and resting-thumb rejection, lift-jitter filtering.

**Performance and connectivity**
- Binary motion frames carrying finger timing; speed-based acceleration;
  frame-aligned sending; batched input injection.
- Dead connections noticed within seconds; reconnection follows the PC to a
  new address.

**Design**
- Shared design system across both apps; landscape and tablet layouts;
  reconnect overlay; talk clock; gesture guide; rebuilt settings.

**Packaging**
- Windows installer with a private-only firewall rule and optional start
  with Windows; real Android application id and release signing;
  per-architecture APKs; CI.

## 1.0.0

First version: trackpad, presenter and keyboard over the local network.

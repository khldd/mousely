import 'enums.dart';

part 'remotes.dart';

/// Bumped whenever the wire format changes incompatibly. The host refuses
/// connections from a client with a different major version.
const int protocolVersion = 2;

/// Every frame is a JSON object with a `t` discriminator plus its own fields.
/// Field names are deliberately terse: pointer motion is sent at up to 120 Hz
/// and short keys keep each frame well inside a single TCP segment.

// ---------------------------------------------------------------------------
// Phone -> Host
// ---------------------------------------------------------------------------

/// A command sent from the phone to the PC.
sealed class ClientMessage {
  const ClientMessage();

  Map<String, dynamic> toJson();

  static ClientMessage fromJson(Map<String, dynamic> j) {
    final t = j['t'];
    if (t is! String) throw ProtocolError('frame is missing its "t" tag');
    return switch (t) {
      'hello' => Hello.fromJson(j),
      'pair' => PairRequest.fromJson(j),
      'mv' => MouseMove.fromJson(j),
      'btn' => MouseButtonEvent.fromJson(j),
      'clk' => MouseClick.fromJson(j),
      'scr' => ScrollCommand.fromJson(j),
      'sld' => SlideCommand.fromJson(j),
      'vol' => VolumeCommand.fromJson(j),
      'med' => MediaCommand.fromJson(j),
      'ptr' => PointerCommand.fromJson(j),
      'dnd' => DndCommand.fromJson(j),
      'txt' => TypeText.fromJson(j),
      'key' => KeyPress.fromJson(j),
      'ping' => Ping.fromJson(j),
      'gst' => GestureCommand.fromJson(j),
      'zm' => ZoomCommand.fromJson(j),
      'feel' => FeelSettings.fromJson(j),
      'pad' => GamepadState.fromJson(j),
      'rmt' => RemoteCommand.fromJson(j),
      'cld' => ClaudeCommand.fromJson(j),
      _ => throw ProtocolError('unknown client frame "$t"'),
    };
  }
}

/// First frame on the control channel. The connection is already
/// authenticated by then — the bearer token travels in the upgrade request —
/// so this only tells the host who is speaking and which protocol.
class Hello extends ClientMessage {
  const Hello({
    required this.deviceName,
    required this.platform,
    required this.deviceId,
    this.version = protocolVersion,
  });

  final String deviceName;
  final String platform;

  /// Stable per-install id of the phone, so pairing the same phone twice
  /// replaces its entry on the PC rather than adding a second one.
  final String deviceId;
  final int version;

  @override
  Map<String, dynamic> toJson() => {
    't': 'hello',
    'name': deviceName,
    'plat': platform,
    'did': deviceId,
    'v': version,
  };

  factory Hello.fromJson(Map<String, dynamic> j) => Hello(
    deviceName: j['name'] as String? ?? 'Unknown device',
    platform: j['plat'] as String? ?? 'unknown',
    deviceId: j['did'] as String? ?? '',
    version: (j['v'] as num?)?.toInt() ?? 0,
  );
}

/// Sent on the pairing channel. Carries either the one-time [secret] from the
/// QR code or the [pin] half of the typed code — never both.
class PairRequest extends ClientMessage {
  const PairRequest({
    required this.deviceName,
    required this.platform,
    required this.deviceId,
    this.secret,
    this.pin,
    this.version = protocolVersion,
  });

  final String deviceName;
  final String platform;
  final String deviceId;
  final String? secret;
  final String? pin;
  final int version;

  @override
  Map<String, dynamic> toJson() => {
    't': 'pair',
    'name': deviceName,
    'plat': platform,
    'did': deviceId,
    'v': version,
    if (secret != null) 'sec': secret,
    if (pin != null) 'pin': pin,
  };

  factory PairRequest.fromJson(Map<String, dynamic> j) => PairRequest(
    deviceName: j['name'] as String? ?? 'Unknown device',
    platform: j['plat'] as String? ?? 'unknown',
    deviceId: j['did'] as String? ?? '',
    secret: j['sec'] as String?,
    pin: j['pin'] as String?,
    version: (j['v'] as num?)?.toInt() ?? 0,
  );
}

/// Relative cursor motion in device-independent units. The host applies its
/// own sensitivity and acceleration, so the phone sends raw deltas.
///
/// [interval] is how long the finger took to cover this distance. With it the
/// host accelerates by real finger *speed*; without it, a frame that happened
/// to batch two touch samples would look twice as fast as one that did not.
class MouseMove extends ClientMessage {
  const MouseMove(this.dx, this.dy, {this.interval});

  final double dx;
  final double dy;
  final Duration? interval;

  @override
  Map<String, dynamic> toJson() => {
    't': 'mv',
    'x': dx,
    'y': dy,
    if (interval != null) 'dt': interval!.inMicroseconds / 1000,
  };

  factory MouseMove.fromJson(Map<String, dynamic> j) => MouseMove(
    (j['x'] as num?)?.toDouble() ?? 0,
    (j['y'] as num?)?.toDouble() ?? 0,
    interval: _interval(j['dt']),
  );
}

Duration? _interval(Object? ms) => ms is num && ms.isFinite && ms >= 0
    ? Duration(microseconds: (ms * 1000).round())
    : null;

/// A button held down or released — the basis of drag.
class MouseButtonEvent extends ClientMessage {
  const MouseButtonEvent(this.button, {required this.pressed});

  final MouseButton button;
  final bool pressed;

  @override
  Map<String, dynamic> toJson() => {'t': 'btn', 'b': button.wire, 'd': pressed};

  factory MouseButtonEvent.fromJson(Map<String, dynamic> j) => MouseButtonEvent(
    MouseButton.fromWire(j['b'] as String? ?? 'l'),
    pressed: j['d'] as bool? ?? false,
  );
}

/// A complete press-and-release.
class MouseClick extends ClientMessage {
  const MouseClick(this.button, {this.count = 1});

  final MouseButton button;

  /// 2 for a double-click.
  final int count;

  @override
  Map<String, dynamic> toJson() => {
    't': 'clk',
    'b': button.wire,
    if (count != 1) 'n': count,
  };

  factory MouseClick.fromJson(Map<String, dynamic> j) => MouseClick(
    MouseButton.fromWire(j['b'] as String? ?? 'l'),
    count: (j['n'] as num?)?.toInt() ?? 1,
  );
}

/// Two-finger scrolling. Positive [dy] scrolls content downward.
class ScrollCommand extends ClientMessage {
  const ScrollCommand(this.dx, this.dy, {this.interval});

  final double dx;
  final double dy;
  final Duration? interval;

  @override
  Map<String, dynamic> toJson() => {
    't': 'scr',
    'x': dx,
    'y': dy,
    if (interval != null) 'dt': interval!.inMicroseconds / 1000,
  };

  factory ScrollCommand.fromJson(Map<String, dynamic> j) => ScrollCommand(
    (j['x'] as num?)?.toDouble() ?? 0,
    (j['y'] as num?)?.toDouble() ?? 0,
    interval: _interval(j['dt']),
  );
}

class SlideCommand extends ClientMessage {
  const SlideCommand(this.action);

  final SlideAction action;

  @override
  Map<String, dynamic> toJson() => {'t': 'sld', 'a': action.wire};

  factory SlideCommand.fromJson(Map<String, dynamic> j) =>
      SlideCommand(SlideAction.fromWire(j['a'] as String? ?? 'next'));
}

class VolumeCommand extends ClientMessage {
  const VolumeCommand(this.action, {this.level});

  final VolumeAction action;

  /// 0.0–1.0, required when [action] is [VolumeAction.set].
  final double? level;

  @override
  Map<String, dynamic> toJson() => {
    't': 'vol',
    'a': action.wire,
    if (level != null) 'l': level,
  };

  factory VolumeCommand.fromJson(Map<String, dynamic> j) => VolumeCommand(
    VolumeAction.fromWire(j['a'] as String? ?? 'up'),
    level: (j['l'] as num?)?.toDouble(),
  );
}

class MediaCommand extends ClientMessage {
  const MediaCommand(this.action);

  final MediaAction action;

  @override
  Map<String, dynamic> toJson() => {'t': 'med', 'a': action.wire};

  factory MediaCommand.fromJson(Map<String, dynamic> j) =>
      MediaCommand(MediaAction.fromWire(j['a'] as String? ?? 'pp'));
}

/// Shows or hides the on-screen digital pointer. While it is visible the
/// overlay tracks the cursor, so ordinary [MouseMove] frames steer it.
class PointerCommand extends ClientMessage {
  const PointerCommand({
    required this.visible,
    this.style = PointerStyle.dot,
    this.size = 0.5,
  });

  final bool visible;
  final PointerStyle style;

  /// 0.0–1.0, scaled by the host into a sensible pixel radius.
  final double size;

  @override
  Map<String, dynamic> toJson() => {
    't': 'ptr',
    'on': visible,
    's': style.wire,
    'sz': size,
  };

  factory PointerCommand.fromJson(Map<String, dynamic> j) => PointerCommand(
    visible: j['on'] as bool? ?? false,
    style: PointerStyle.fromWire(j['s'] as String? ?? 'dot'),
    size: (j['sz'] as num?)?.toDouble() ?? 0.5,
  );
}

/// Silences Windows notifications for the duration of a talk.
class DndCommand extends ClientMessage {
  const DndCommand({required this.enabled});

  final bool enabled;

  @override
  Map<String, dynamic> toJson() => {'t': 'dnd', 'on': enabled};

  factory DndCommand.fromJson(Map<String, dynamic> j) =>
      DndCommand(enabled: j['on'] as bool? ?? false);
}

/// Types a literal string on the host, including non-ASCII characters.
class TypeText extends ClientMessage {
  const TypeText(this.text);

  final String text;

  @override
  Map<String, dynamic> toJson() => {'t': 'txt', 's': text};

  factory TypeText.fromJson(Map<String, dynamic> j) =>
      TypeText(j['s'] as String? ?? '');
}

class KeyPress extends ClientMessage {
  const KeyPress(this.key);

  final SpecialKey key;

  @override
  Map<String, dynamic> toJson() => {'t': 'key', 'k': key.wire};

  factory KeyPress.fromJson(Map<String, dynamic> j) =>
      KeyPress(SpecialKey.fromWire(j['k'] as String? ?? 'esc'));
}

/// A multi-finger gesture's system action.
class GestureCommand extends ClientMessage {
  const GestureCommand(this.action);

  final GestureAction action;

  @override
  Map<String, dynamic> toJson() => {'t': 'gst', 'g': action.wire};

  factory GestureCommand.fromJson(Map<String, dynamic> j) =>
      GestureCommand(GestureAction.fromWire(j['g'] as String? ?? ''));
}

/// Pinch to zoom, in wheel notches; positive zooms in.
class ZoomCommand extends ClientMessage {
  const ZoomCommand(this.amount);

  final double amount;

  @override
  Map<String, dynamic> toJson() => {'t': 'zm', 'z': amount};

  factory ZoomCommand.fromJson(Map<String, dynamic> j) =>
      ZoomCommand((j['z'] as num?)?.toDouble() ?? 0);
}

/// How the pointer should respond, as chosen on the phone.
///
/// The phone owns every "feel" setting, so there is one place to tune it and
/// it follows the phone from PC to PC. Sent after hello and on every change.
class FeelSettings extends ClientMessage {
  const FeelSettings({
    required this.acceleration,
    required this.scrollSpeed,
    required this.naturalScrolling,
  });

  /// 0 (none) to 1.2.
  final double acceleration;

  /// 0.3 to 3.
  final double scrollSpeed;
  final bool naturalScrolling;

  @override
  Map<String, dynamic> toJson() => {
    't': 'feel',
    'acc': acceleration,
    'scr': scrollSpeed,
    'nat': naturalScrolling,
  };

  factory FeelSettings.fromJson(Map<String, dynamic> j) => FeelSettings(
    acceleration: (j['acc'] as num?)?.toDouble() ?? 0.35,
    scrollSpeed: (j['scr'] as num?)?.toDouble() ?? 1,
    naturalScrolling: j['nat'] as bool? ?? true,
  );
}

/// Round-trip probe; the host echoes [seq] back in a [Pong] so the app can
/// display live latency.
class Ping extends ClientMessage {
  const Ping(this.seq);

  final int seq;

  @override
  Map<String, dynamic> toJson() => {'t': 'ping', 'n': seq};

  factory Ping.fromJson(Map<String, dynamic> j) =>
      Ping((j['n'] as num?)?.toInt() ?? 0);
}

// ---------------------------------------------------------------------------
// Host -> Phone
// ---------------------------------------------------------------------------

/// A reply or push sent from the PC to the phone.
sealed class HostMessage {
  const HostMessage();

  Map<String, dynamic> toJson();

  static HostMessage fromJson(Map<String, dynamic> j) {
    final t = j['t'];
    if (t is! String) throw ProtocolError('frame is missing its "t" tag');
    return switch (t) {
      'welcome' => Welcome.fromJson(j),
      'pairwait' => const PairPending(),
      'pairfail' => PairFailed.fromJson(j),
      'state' => HostState.fromJson(j),
      'kbd' => KeyboardHint.fromJson(j),
      'pong' => Pong.fromJson(j),
      'err' => HostError.fromJson(j),
      'cldw' => ClaudeWindows.fromJson(j),
      _ => throw ProtocolError('unknown host frame "$t"'),
    };
  }
}

/// Sent once pairing succeeds, and again at the start of every control
/// session. [token] is the credential for the *next* connection: the host
/// issues a fresh one each time, so a token is only ever useful once.
class Welcome extends HostMessage {
  const Welcome({
    required this.token,
    required this.hostId,
    required this.hostName,
    required this.hostVersion,
    this.version = protocolVersion,
  });

  final String token;
  final String hostId;
  final String hostName;
  final String hostVersion;
  final int version;

  @override
  Map<String, dynamic> toJson() => {
    't': 'welcome',
    'tok': token,
    'hid': hostId,
    'host': hostName,
    'hv': hostVersion,
    'v': version,
  };

  factory Welcome.fromJson(Map<String, dynamic> j) => Welcome(
    token: j['tok'] as String? ?? '',
    hostId: j['hid'] as String? ?? '',
    hostName: j['host'] as String? ?? 'PC',
    hostVersion: j['hv'] as String? ?? '?',
    version: (j['v'] as num?)?.toInt() ?? 0,
  );
}

/// The code was right; the host is now waiting for someone to click "Allow"
/// on the PC.
class PairPending extends HostMessage {
  const PairPending();

  @override
  Map<String, dynamic> toJson() => {'t': 'pairwait'};
}

class PairFailed extends HostMessage {
  const PairFailed(this.reason, {this.attemptsLeft});

  final PairFailure reason;
  final int? attemptsLeft;

  @override
  Map<String, dynamic> toJson() => {
    't': 'pairfail',
    'r': reason.wire,
    if (attemptsLeft != null) 'left': attemptsLeft,
  };

  factory PairFailed.fromJson(Map<String, dynamic> j) => PairFailed(
    PairFailure.fromWire(j['r'] as String? ?? 'pin'),
    attemptsLeft: (j['left'] as num?)?.toInt(),
  );
}

/// Pushed whenever host-side state changes, so the phone's controls stay in
/// sync with what the PC is actually doing.
class HostState extends HostMessage {
  const HostState({
    required this.volume,
    required this.muted,
    required this.dndEnabled,
    required this.pointerVisible,
    this.virtualPad = false,
  });

  /// 0.0–1.0.
  final double volume;
  final bool muted;
  final bool dndEnabled;
  final bool pointerVisible;

  /// True when the PC can present the gamepad as a real Xbox controller;
  /// false means it maps buttons to keyboard keys instead.
  final bool virtualPad;

  @override
  Map<String, dynamic> toJson() => {
    't': 'state',
    'vol': volume,
    'mute': muted,
    'dnd': dndEnabled,
    'ptr': pointerVisible,
    if (virtualPad) 'pad': true,
  };

  factory HostState.fromJson(Map<String, dynamic> j) => HostState(
    volume: (j['vol'] as num?)?.toDouble() ?? 0,
    muted: j['mute'] as bool? ?? false,
    dndEnabled: j['dnd'] as bool? ?? false,
    pointerVisible: j['ptr'] as bool? ?? false,
    virtualPad: j['pad'] as bool? ?? false,
  );
}

/// Sent just after a click, reporting whether focus landed on something the
/// user can type into.
///
/// This is what lets the phone raise its keyboard the moment you tap a text
/// box on the PC, instead of making you reach for the keyboard button as a
/// separate step.
class KeyboardHint extends HostMessage {
  const KeyboardHint({required this.textFieldFocused});

  final bool textFieldFocused;

  @override
  Map<String, dynamic> toJson() => {'t': 'kbd', 'on': textFieldFocused};

  factory KeyboardHint.fromJson(Map<String, dynamic> j) =>
      KeyboardHint(textFieldFocused: j['on'] as bool? ?? false);
}

class Pong extends HostMessage {
  const Pong(this.seq);

  final int seq;

  @override
  Map<String, dynamic> toJson() => {'t': 'pong', 'n': seq};

  factory Pong.fromJson(Map<String, dynamic> j) =>
      Pong((j['n'] as num?)?.toInt() ?? 0);
}

class HostError extends HostMessage {
  const HostError(this.message);

  final String message;

  @override
  Map<String, dynamic> toJson() => {'t': 'err', 'm': message};

  factory HostError.fromJson(Map<String, dynamic> j) =>
      HostError(j['m'] as String? ?? 'unknown error');
}

part of 'messages.dart';

/// The state of the on-screen gamepad: every button, both triggers, both
/// sticks. Sent whenever it changes, and every frame while a stick is held.
///
/// Button bits are the Xbox controller's own (XUSB) layout, so the PC can hand
/// them to a virtual controller unchanged.
class GamepadState extends ClientMessage {
  const GamepadState({
    this.buttons = 0,
    this.leftTrigger = 0,
    this.rightTrigger = 0,
    this.leftX = 0,
    this.leftY = 0,
    this.rightX = 0,
    this.rightY = 0,
  });

  static const dpadUp = 0x0001;
  static const dpadDown = 0x0002;
  static const dpadLeft = 0x0004;
  static const dpadRight = 0x0008;
  static const start = 0x0010;
  static const back = 0x0020;
  static const leftThumb = 0x0040;
  static const rightThumb = 0x0080;
  static const leftShoulder = 0x0100;
  static const rightShoulder = 0x0200;
  static const guide = 0x0400;
  static const a = 0x1000;
  static const b = 0x2000;
  static const x = 0x4000;
  static const y = 0x8000;

  /// Bitmask of pressed buttons.
  final int buttons;

  /// 0–255.
  final int leftTrigger;
  final int rightTrigger;

  /// -32768–32767; up is positive Y, as on a real controller.
  final int leftX;
  final int leftY;
  final int rightX;
  final int rightY;

  bool pressed(int button) => buttons & button != 0;

  bool get isNeutral =>
      buttons == 0 &&
      leftTrigger == 0 &&
      rightTrigger == 0 &&
      leftX == 0 &&
      leftY == 0 &&
      rightX == 0 &&
      rightY == 0;

  /// True while a stick or trigger is off centre, so the phone keeps the
  /// state flowing.
  bool get isAnalogActive =>
      leftTrigger != 0 ||
      rightTrigger != 0 ||
      leftX != 0 ||
      leftY != 0 ||
      rightX != 0 ||
      rightY != 0;

  @override
  Map<String, dynamic> toJson() => {
    't': 'pad',
    'b': buttons,
    'lt': leftTrigger,
    'rt': rightTrigger,
    'lx': leftX,
    'ly': leftY,
    'rx': rightX,
    'ry': rightY,
  };

  static int _clamp(Object? v, int min, int max) =>
      ((v as num?)?.toInt() ?? 0).clamp(min, max);

  factory GamepadState.fromJson(Map<String, dynamic> j) => GamepadState(
    buttons: _clamp(j['b'], 0, 0xFFFF),
    leftTrigger: _clamp(j['lt'], 0, 255),
    rightTrigger: _clamp(j['rt'], 0, 255),
    leftX: _clamp(j['lx'], -32768, 32767),
    leftY: _clamp(j['ly'], -32768, 32767),
    rightX: _clamp(j['rx'], -32768, 32767),
    rightY: _clamp(j['ry'], -32768, 32767),
  );

  @override
  bool operator ==(Object other) =>
      other is GamepadState &&
      other.buttons == buttons &&
      other.leftTrigger == leftTrigger &&
      other.rightTrigger == rightTrigger &&
      other.leftX == leftX &&
      other.leftY == leftY &&
      other.rightX == rightX &&
      other.rightY == rightY;

  @override
  int get hashCode => Object.hash(
    buttons,
    leftTrigger,
    rightTrigger,
    leftX,
    leftY,
    rightX,
    rightY,
  );
}

/// Media remote buttons. A closed list, each mapped to a fixed key on the PC,
/// matching what YouTube, Netflix, VLC and most players understand.
enum RemoteAction {
  playPause('pp'),
  previous('prev'),
  next('next'),
  stop('stop'),

  /// Arrow keys: about 5 s in most web players, 10 s in some apps.
  seekBack('seekb'),
  seekForward('seekf'),

  /// J and L: 10 s in YouTube.
  jumpBack('jumpb'),
  jumpForward('jumpf'),

  /// F.
  fullscreen('full'),

  /// Esc.
  exitFullscreen('exitfull'),

  /// C.
  captions('cc'),

  /// System mute.
  mute('mute'),

  /// Shift+, and Shift+. — playback speed in YouTube.
  slower('slower'),
  faster('faster');

  const RemoteAction(this.wire);
  final String wire;

  static RemoteAction fromWire(String w) => RemoteAction.values.firstWhere(
    (v) => v.wire == w,
    orElse: () => throw ProtocolError('unknown remote action "$w"'),
  );
}

class RemoteCommand extends ClientMessage {
  const RemoteCommand(this.action);

  final RemoteAction action;

  @override
  Map<String, dynamic> toJson() => {'t': 'rmt', 'a': action.wire};

  factory RemoteCommand.fromJson(Map<String, dynamic> j) =>
      RemoteCommand(RemoteAction.fromWire(j['a'] as String? ?? ''));
}

/// What the Claude remote can do. Every action except [list] first brings the
/// chosen Claude window to the front, then presses fixed keys in it.
enum ClaudeAction {
  /// Ask for the open Claude windows.
  list('list'),

  /// Bring the window to the front.
  focus('focus'),

  /// Type [ClaudeCommand.text] and press Enter.
  prompt('prompt'),

  /// Type [ClaudeCommand.text] without sending it.
  type('type'),

  /// Claude Code permission prompt: "Yes" (1), "Yes, and don't ask again" (2),
  /// "No" (Esc).
  approve('yes'),
  approveAlways('always'),
  reject('no'),

  /// Esc: stop Claude mid-response.
  interrupt('stop'),

  /// Shift+Tab: Claude Code's mode switch (plan, auto-accept, normal).
  cycleMode('mode'),

  /// Navigation inside a prompt or menu.
  up('up'),
  down('down'),
  enter('enter'),

  /// Page Up / Page Down through the conversation.
  scrollUp('pgup'),
  scrollDown('pgdn');

  const ClaudeAction(this.wire);
  final String wire;

  static ClaudeAction fromWire(String w) => ClaudeAction.values.firstWhere(
    (v) => v.wire == w,
    orElse: () => throw ProtocolError('unknown Claude action "$w"'),
  );
}

class ClaudeCommand extends ClientMessage {
  const ClaudeCommand(this.action, {this.windowId, this.text});

  final ClaudeAction action;

  /// Which window, from [ClaudeWindows]. The most recently used Claude
  /// window when absent.
  final String? windowId;

  final String? text;

  @override
  Map<String, dynamic> toJson() => {
    't': 'cld',
    'a': action.wire,
    if (windowId != null) 'w': windowId,
    if (text != null) 's': text,
  };

  factory ClaudeCommand.fromJson(Map<String, dynamic> j) => ClaudeCommand(
    ClaudeAction.fromWire(j['a'] as String? ?? ''),
    windowId: j['w'] as String?,
    text: j['s'] as String?,
  );
}

enum ClaudeKind {
  desktop('desktop'),
  code('code');

  const ClaudeKind(this.wire);
  final String wire;

  static ClaudeKind fromWire(String w) =>
      w == 'code' ? ClaudeKind.code : ClaudeKind.desktop;
}

/// One Claude window open on the PC.
class ClaudeWindowInfo {
  const ClaudeWindowInfo({
    required this.id,
    required this.kind,
    required this.title,
    this.active = false,
  });

  final String id;
  final ClaudeKind kind;

  /// The window title. Claude Code puts its current task here.
  final String title;

  /// The window currently in front.
  final bool active;

  Map<String, dynamic> toJson() => {
    'id': id,
    'k': kind.wire,
    'title': title,
    if (active) 'on': true,
  };

  factory ClaudeWindowInfo.fromJson(Map<String, dynamic> j) => ClaudeWindowInfo(
    id: j['id'] as String? ?? '',
    kind: ClaudeKind.fromWire(j['k'] as String? ?? ''),
    title: j['title'] as String? ?? '',
    active: j['on'] as bool? ?? false,
  );
}

/// The Claude windows open on the PC, sent in answer to [ClaudeAction.list].
class ClaudeWindows extends HostMessage {
  const ClaudeWindows(this.windows);

  final List<ClaudeWindowInfo> windows;

  @override
  Map<String, dynamic> toJson() => {
    't': 'cldw',
    'w': [for (final w in windows) w.toJson()],
  };

  factory ClaudeWindows.fromJson(Map<String, dynamic> j) => ClaudeWindows([
    for (final w in (j['w'] as List? ?? const []))
      if (w is Map<String, dynamic>) ClaudeWindowInfo.fromJson(w),
  ]);
}

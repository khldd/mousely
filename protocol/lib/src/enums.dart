/// Wire-stable enums shared by the Mousely host and phone app.
///
/// Every enum carries an explicit [wire] string rather than relying on
/// `Enum.name` or index, so reordering or renaming a case in Dart can never
/// silently break compatibility with an already-installed app or host.
library;

/// A physical mouse button.
enum MouseButton {
  left('l'),
  right('r'),
  middle('m');

  const MouseButton(this.wire);
  final String wire;

  static MouseButton fromWire(String w) => switch (w) {
        'l' => MouseButton.left,
        'r' => MouseButton.right,
        'm' => MouseButton.middle,
        _ => throw ProtocolError('unknown mouse button "$w"'),
      };
}

/// Presentation navigation and screen-blanking actions.
enum SlideAction {
  next('next'),
  previous('prev'),
  first('first'),
  last('last'),

  /// Begin the slideshow from the first slide (F5 in PowerPoint).
  start('start'),

  /// Leave the slideshow (Esc).
  end('end'),

  /// Blank to black (B in PowerPoint) — toggles.
  blackScreen('black'),

  /// Blank to white (W in PowerPoint) — toggles.
  whiteScreen('white');

  const SlideAction(this.wire);
  final String wire;

  static SlideAction fromWire(String w) => SlideAction.values.firstWhere(
        (v) => v.wire == w,
        orElse: () => throw ProtocolError('unknown slide action "$w"'),
      );
}

/// System volume actions.
enum VolumeAction {
  up('up'),
  down('down'),
  toggleMute('mute'),

  /// Set an absolute level; requires [VolumeCommand.level].
  set('set');

  const VolumeAction(this.wire);
  final String wire;

  static VolumeAction fromWire(String w) => VolumeAction.values.firstWhere(
        (v) => v.wire == w,
        orElse: () => throw ProtocolError('unknown volume action "$w"'),
      );
}

/// Media transport actions, delivered as virtual media keys.
enum MediaAction {
  playPause('pp'),
  next('next'),
  previous('prev'),
  stop('stop');

  const MediaAction(this.wire);
  final String wire;

  static MediaAction fromWire(String w) => MediaAction.values.firstWhere(
        (v) => v.wire == w,
        orElse: () => throw ProtocolError('unknown media action "$w"'),
      );
}

/// Visual style for the on-screen digital pointer.
enum PointerStyle {
  /// A glowing red dot, like a laser pointer.
  dot('dot'),

  /// Dims the whole screen except a circle around the cursor.
  spotlight('spot'),

  /// A translucent highlight ring that trails the cursor.
  ring('ring');

  const PointerStyle(this.wire);
  final String wire;

  static PointerStyle fromWire(String w) => PointerStyle.values.firstWhere(
        (v) => v.wire == w,
        orElse: () => throw ProtocolError('unknown pointer style "$w"'),
      );
}

/// Non-printable keys the app can ask the host to press.
enum SpecialKey {
  escape('esc'),
  enter('enter'),
  tab('tab'),
  backspace('bksp'),
  delete('del'),
  arrowUp('up'),
  arrowDown('down'),
  arrowLeft('left'),
  arrowRight('right'),
  pageUp('pgup'),
  pageDown('pgdn'),
  home('home'),
  end('end'),
  space('space'),
  f5('f5'),
  altTab('alttab'),
  winD('wind'),
  winTab('wintab');

  const SpecialKey(this.wire);
  final String wire;

  static SpecialKey fromWire(String w) => SpecialKey.values.firstWhere(
        (v) => v.wire == w,
        orElse: () => throw ProtocolError('unknown special key "$w"'),
      );
}

/// System actions a multi-finger gesture can trigger.
///
/// Deliberately a closed list mapped to fixed shortcuts on the PC, rather than
/// a "press any key combination" message: a paired phone can do what these
/// gestures do and no more.
enum GestureAction {
  /// Win+Tab.
  taskView('taskview'),

  /// Win+D.
  showDesktop('desktop'),

  /// Ctrl+Win+Left / Right.
  previousDesktop('deskprev'),
  nextDesktop('desknext'),

  /// Win+N.
  notifications('notify'),

  /// Win+A.
  quickSettings('quick'),

  /// Browser Back / Forward keys.
  back('back'),
  forward('fwd'),

  /// Win+Left / Right / Up / Down.
  snapLeft('snapl'),
  snapRight('snapr'),
  maximize('max'),
  minimize('min'),

  playPause('play'),

  /// The app switcher: Alt is held from [switcherOpen] until [switcherClose],
  /// with Tab / Shift+Tab in between to move through the windows.
  switcherOpen('swopen'),
  switcherNext('swnext'),
  switcherPrevious('swprev'),
  switcherClose('swclose'),

  /// Leaves the switcher without changing window.
  switcherCancel('swcancel');

  const GestureAction(this.wire);
  final String wire;

  static GestureAction fromWire(String w) => GestureAction.values.firstWhere(
        (v) => v.wire == w,
        orElse: () => throw ProtocolError('unknown gesture "$w"'),
      );
}

/// Why a pairing attempt was rejected.
enum PairFailure {
  wrongPin('pin'),
  expired('expired'),
  tooManyAttempts('throttled'),
  rejected('rejected'),

  /// The pairing window on the PC is not open.
  closed('closed'),

  /// Someone clicked "Deny" on the PC.
  denied('denied');

  const PairFailure(this.wire);
  final String wire;

  static PairFailure fromWire(String w) => PairFailure.values.firstWhere(
        (v) => v.wire == w,
        orElse: () => throw ProtocolError('unknown pair failure "$w"'),
      );
}

/// Thrown when a frame cannot be understood. Callers should treat this as a
/// protocol-level fault and close the offending connection rather than crash.
class ProtocolError implements Exception {
  ProtocolError(this.message);
  final String message;

  @override
  String toString() => 'ProtocolError: $message';
}

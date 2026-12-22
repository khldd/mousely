import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show Offset, Size;

import 'package:mousely_protocol/mousely_protocol.dart' as proto;

/// What a horizontal multi-finger swipe does.
enum HorizontalSwipe {
  /// Hold-and-slide app switcher, like Alt+Tab.
  appSwitcher('Switch apps'),

  /// Previous / next virtual desktop.
  desktops('Switch desktops'),

  /// Browser back / forward.
  backForward('Back and forward'),

  /// Snap the window to the left or right half.
  snap('Snap window'),
  none('Nothing');

  const HorizontalSwipe(this.label);
  final String label;
}

/// How aggressively large or resting contacts are ignored.
enum PalmRejection {
  off('Off'),
  normal('Normal'),
  strong('Strong');

  const PalmRejection(this.label);
  final String label;

  /// Contact radius, in logical pixels, above which a touch is a palm. A
  /// flat fingertip, as used for three and four finger gestures, reaches
  /// about 30; a palm is well beyond 40.
  double get radius => switch (this) {
    PalmRejection.off => double.infinity,
    PalmRejection.normal => 40,
    PalmRejection.strong => 32,
  };
}

/// Tunables for [GestureEngine]. Plain mutable fields: settings changes apply
/// on the next touch.
class GestureConfig {
  GestureConfig({
    this.tapToClick = true,
    this.tapTimeout = const Duration(milliseconds: 200),
    this.tapSlop = 10,
    this.multiTapWindow = const Duration(milliseconds: 320),
    this.longPressDrag = true,
    this.longPressDelay = const Duration(milliseconds: 450),
    this.dragLock = false,
    this.threeFingerDrag = false,
    this.pointerSpeed = 1.0,
    this.momentum = true,
    this.palmRejection = PalmRejection.normal,
    this.threeHorizontal = HorizontalSwipe.appSwitcher,
    this.threeUp = proto.GestureAction.taskView,
    this.threeDown = proto.GestureAction.showDesktop,
    this.fourHorizontal = HorizontalSwipe.desktops,
    this.fourUp = proto.GestureAction.taskView,
    this.fourDown = proto.GestureAction.showDesktop,
    this.fourTap = proto.GestureAction.notifications,
    this.edgeSwipe = false,
    this.pointerOnly = false,
  });

  bool tapToClick;

  /// Longest a touch may last and still count as a tap.
  Duration tapTimeout;

  /// How far a finger may wander and still count as a tap.
  double tapSlop;

  /// How soon a second tap must follow to count towards a double tap, or to
  /// start a tap-and-a-half drag.
  Duration multiTapWindow;

  bool longPressDrag;
  Duration longPressDelay;

  /// After a drag, lifting keeps the button held so the finger can be
  /// repositioned; a tap drops it.
  bool dragLock;

  /// Three fingers moving together drag, as on a Mac.
  bool threeFingerDrag;

  /// Multiplier on cursor movement.
  double pointerSpeed;

  /// Scrolling coasts on after the fingers lift.
  bool momentum;

  PalmRejection palmRejection;

  HorizontalSwipe threeHorizontal;
  proto.GestureAction? threeUp;
  proto.GestureAction? threeDown;
  HorizontalSwipe fourHorizontal;
  proto.GestureAction? fourUp;
  proto.GestureAction? fourDown;
  proto.GestureAction? fourTap;

  /// Two fingers swiping in from the pad's left or right edge go back and
  /// forward instead of scrolling.
  bool edgeSwipe;

  /// Only move the cursor: no taps, scrolling or gestures. For the presenter's
  /// aiming pad.
  bool pointerOnly;
}

/// Feedback the UI shows or plays.
enum FeedbackKind {
  tap,
  dragStart,
  dragLocked,
  dragEnd,
  scrollStart,
  pinchStart,
  swipeStep,
  swipeAction,
  momentumStop,
}

class GestureFeedback {
  const GestureFeedback(
    this.kind,
    this.position, {
    this.fingers = 1,
    this.action,
  });

  final FeedbackKind kind;
  final Offset position;
  final int fingers;
  final proto.GestureAction? action;
}

/// Where recognised gestures go. The real one is the network link; tests use
/// a recorder.
abstract interface class GestureSink {
  void move(double dx, double dy, Duration at);
  void scroll(double dx, double dy, Duration at);
  void click(proto.MouseButton button);
  void button(proto.MouseButton button, {required bool pressed});
  void zoom(double notches);
  void action(proto.GestureAction action);
  void feedback(GestureFeedback feedback);
}

/// What the engine is doing right now, for the trackpad to draw.
enum GesturePhase {
  idle,

  /// Fingers are down but it is not yet clear what they are doing.
  undecided,
  pointing,
  dragging,

  /// Lifted mid-drag with drag lock on; the button is still held.
  dragLocked,
  scrolling,
  pinching,
  swiping,

  /// A gesture has ended but fingers are still on the glass; they are ignored
  /// until they lift.
  finished,
}

/// One finger on the glass, as the trackpad should draw it.
class TouchPoint {
  TouchPoint._(this.id, this.start, this.startTime) : position = start;

  final int id;
  final Offset start;
  final Duration startTime;
  Offset position;
  double radius = 0;
  bool palm = false;

  /// Where this finger was when the current set of fingers last changed.
  Offset setStart = Offset.zero;
  bool resting = false;
  double travel = 0;

  bool get active => !palm && !resting;
}

/// Turns raw touches into trackpad gestures.
///
/// Knows nothing about widgets or the network: pointer samples come in
/// through [down], [move], [up] and [cancel]; recognised gestures go out
/// through a [GestureSink]. That keeps every rule here testable with a
/// scripted sequence of touches.
class GestureEngine {
  GestureEngine({required this.sink, GestureConfig? config})
    : config = config ?? GestureConfig();

  final GestureSink sink;
  GestureConfig config;

  /// Size of the touch surface, for edge swipes.
  Size padSize = Size.zero;

  /// Called whenever something the trackpad draws has changed.
  void Function()? onChanged;

  final Map<int, TouchPoint> _contacts = {};

  Iterable<TouchPoint> get touches => _contacts.values;

  GesturePhase _phase = GesturePhase.idle;
  GesturePhase get phase => _phase;

  /// Fingers involved in the current swipe, for the trackpad's hint.
  int swipeFingers = 0;

  /// Direction of the current swipe once known, for the hint.
  Offset swipeDirection = Offset.zero;

  // Sequence state: one "sequence" runs from the first active finger landing
  // to the last one lifting.
  Duration _sequenceStart = Duration.zero;
  int _maxFingers = 0;
  bool _committed = false;
  bool _suppressTap = false;

  // Centroid tracking over the active contacts.
  Set<int> _anchorIds = const {};
  Offset _anchor = Offset.zero;
  Offset _setStartCentroid = Offset.zero;
  double _setStartSpread = 0;
  Offset _undecidedTravel = Offset.zero;
  Duration _lastTime = Duration.zero;

  // Tap memory for double taps and tap-and-a-half drags.
  Duration? _lastTapAt;
  Offset? _lastTapPosition;
  bool _tapDragArmed = false;

  // Dragging.
  bool _buttonHeld = false;

  /// A long press has armed a drag; the button goes down once the finger
  /// moves. Pressing it at the long press itself would turn a thumb resting
  /// on the glass into a held mouse button.
  bool _dragArmed = false;
  bool _dragFromThreeFingers = false;
  Timer? _longPressTimer;
  Timer? _releaseTimer;

  // Scrolling.
  _Axis _scrollAxis = _Axis.free;
  final List<(Duration, Offset)> _scrollSamples = [];
  Timer? _momentumTimer;
  Offset _momentumVelocity = Offset.zero;

  // Pinching.
  double _lastSpread = 0;

  // Swiping.
  Offset _swipeStart = Offset.zero;
  bool _swipeFired = false;
  bool _switcherOpen = false;
  double _switcherAnchor = 0;
  HorizontalSwipe _swipeMode = HorizontalSwipe.none;
  _Axis _swipeAxis = _Axis.free;

  // Lift-jitter guard: tiny movements are held back a moment, and dropped if
  // the finger lifts before the moment is up.
  Offset _held = Offset.zero;
  Duration _heldAt = Duration.zero;
  Timer? _heldTimer;

  static const _jitterPixels = 1.5;
  static const _jitterHold = Duration(milliseconds: 25);
  static const _restingAge = Duration(milliseconds: 500);
  static const _swipeSlop = 28.0;
  static const _swipeTrigger = 70.0;
  static const _switcherStep = 70.0;
  static const _edgeBand = 24.0;
  static const _momentumFrame = Duration(milliseconds: 16);
  static const _momentumFriction = 0.95;
  static const _momentumMinSpeed = 0.35;
  static const _momentumStopSpeed = 0.02;
  static const _zoomGain = 3.0;
  static const _threeFingerDragGrace = Duration(milliseconds: 350);
  static const _dragLockTimeout = Duration(milliseconds: 1500);

  /// Fingers rarely land together. One that lands this soon after the first
  /// joins the gesture even if the earlier fingers already started pointing
  /// or scrolling, so a quick three-finger swipe is not taken for a scroll.
  static const _joinWindow = Duration(milliseconds: 250);

  /// How long a multi-finger touch waits after its newest finger lands
  /// before deciding, in case another is on its way. Nothing is lost: the
  /// decision is made on the distance covered since the set formed.
  static const _settle = Duration(milliseconds: 40);
  Duration _lastLandedAt = Duration.zero;

  // -------------------------------------------------------------------------
  // Input
  // -------------------------------------------------------------------------

  void down(int id, Offset position, Duration time, {double radius = 0}) {
    _lastTime = time;
    final wasMomentum = _momentumTimer != null;
    _stopMomentum(feedback: true, at: position);

    final contact = TouchPoint._(id, position, time)..radius = radius;
    contact.palm = radius > config.palmRejection.radius;
    _contacts[id] = contact;

    final activeBefore = _active.where((c) => c.id != id).toList();

    if (activeBefore.isEmpty && contact.active) {
      _beginSequence(time, position, stoppedMomentum: wasMomentum);
    } else if (contact.active &&
        config.palmRejection != PalmRejection.off &&
        (_phase == GesturePhase.undecided)) {
      // A finger that has sat still for a while before another lands is a
      // resting thumb, not part of the gesture. The sequence starts over
      // without it, so it cannot turn a tap into a two-finger tap.
      var restarted = false;
      for (final other in activeBefore) {
        if (other.travel < config.tapSlop &&
            time - other.startTime >= _restingAge) {
          other.resting = true;
          restarted = true;
        }
      }
      if (restarted) _beginSequence(time, position, stoppedMomentum: false);
    }

    if (_phase == GesturePhase.dragLocked && contact.active) {
      // Back on the glass mid-lock: moving carries on dragging, a tap drops
      // it. Deciding which is the same question as for any new touch.
      _releaseTimer?.cancel();
      _phase = GesturePhase.undecided;
      _sequenceStart = time;
      _committed = false;
      _suppressTap = false;
    }

    if (contact.active) _lastLandedAt = time;
    if (contact.active && _canJoin(time)) {
      // A late finger of a multi-finger gesture: decide again with it.
      _discardHeld();
      _phase = GesturePhase.undecided;
      _undecidedTravel = Offset.zero;
      _scrollSamples.clear();
    }

    _maxFingers = math.max(_maxFingers, _active.length);
    _reanchor();
    _armLongPress();
    _changed();
  }

  void move(int id, Offset position, Duration time, {double radius = 0}) {
    final contact = _contacts[id];
    if (contact == null) return;
    _lastTime = time;

    contact
      ..position = position
      ..travel = math.max(contact.travel, (position - contact.start).distance);
    if (radius > contact.radius) contact.radius = radius;
    // A contact growing into a palm is only dropped before the gesture is
    // decided. Mid-gesture, fingers flatten as they slide; dropping one
    // would turn a three-finger swipe into a scroll halfway through.
    if (!contact.palm &&
        _phase == GesturePhase.undecided &&
        !_committed &&
        contact.radius > config.palmRejection.radius) {
      contact.palm = true;
    }

    final active = _active;
    final ids = {for (final c in active) c.id};
    if (!_sameIds(ids, _anchorIds)) {
      _reanchor();
      _changed();
      return;
    }
    if (active.isEmpty) return;

    final centroid = _centroid(active);
    final delta = centroid - _anchor;
    _anchor = centroid;

    switch (_phase) {
      case GesturePhase.idle:
      case GesturePhase.finished:
      case GesturePhase.dragLocked:
        break;
      case GesturePhase.undecided:
        _undecidedTravel += delta;
        _classify(active, centroid, time);
      case GesturePhase.pointing:
      case GesturePhase.dragging:
        _point(delta, time);
      case GesturePhase.scrolling:
        _scroll(delta, centroid, time);
      case GesturePhase.pinching:
        _pinch(active);
      case GesturePhase.swiping:
        _swipe(centroid);
    }
    _changed();
  }

  void up(int id, Duration time) {
    final contact = _contacts.remove(id);
    if (contact == null) return;
    _lastTime = time;

    final active = _active;
    if (active.isNotEmpty) {
      // Fewer fingers than the gesture needs: it is over.
      if (_phase == GesturePhase.scrolling) {
        _endScroll(time, contact.position);
      } else if (_phase == GesturePhase.pinching) {
        _phase = GesturePhase.finished;
      }
      _reanchor();
      _changed();
      return;
    }

    if (contact.active || _contacts.isEmpty) {
      _endSequence(time, contact);
    }
    _changed();
  }

  void cancel(int id) {
    final contact = _contacts.remove(id);
    if (contact == null) return;
    if (_active.isEmpty) {
      _discardHeld();
      _cancelTimers();
      _closeSwitcher(cancel: true);
      if (_buttonHeld && _phase != GesturePhase.dragLocked) _release();
      _phase = GesturePhase.idle;
    }
    _reanchor();
    _changed();
  }

  /// Lets go of everything: buttons, the app switcher, momentum. Called when
  /// the trackpad goes away or the connection drops.
  void reset() {
    _cancelTimers();
    _stopMomentum();
    _discardHeld();
    _closeSwitcher(cancel: true);
    if (_buttonHeld) _release();
    _contacts.clear();
    _phase = GesturePhase.idle;
    _changed();
  }

  void dispose() => reset();

  // -------------------------------------------------------------------------
  // Sequences
  // -------------------------------------------------------------------------

  void _beginSequence(
    Duration time,
    Offset position, {
    required bool stoppedMomentum,
  }) {
    _sequenceStart = time;
    _maxFingers = 0;
    _committed = false;
    _dragArmed = false;
    _suppressTap = stoppedMomentum;
    _undecidedTravel = Offset.zero;
    if (_phase != GesturePhase.dragLocked) _phase = GesturePhase.undecided;

    // A second touch soon after a tap, near it, may become a drag.
    final lastTap = _lastTapAt;
    final lastPos = _lastTapPosition;
    _tapDragArmed =
        lastTap != null &&
        lastPos != null &&
        time - lastTap <= config.multiTapWindow &&
        (position - lastPos).distance < 60;
  }

  void _endSequence(Duration time, TouchPoint lifted) {
    _longPressTimer?.cancel();
    switch (_phase) {
      case GesturePhase.undecided:
        if (_dragArmed && !_buttonHeld) {
          // Armed but never moved: nothing was picked up, nothing to drop.
          _dragArmed = false;
          sink.feedback(GestureFeedback(FeedbackKind.dragEnd, lifted.position));
        } else {
          _maybeTap(time, lifted.position);
        }
        _phase = GesturePhase.idle;
      case GesturePhase.pointing:
        _discardHeld(ifRecentAt: time);
        _phase = GesturePhase.idle;
      case GesturePhase.dragging:
        _discardHeld(ifRecentAt: time);
        _endDrag(lifted.position);
      case GesturePhase.scrolling:
        _endScroll(time, lifted.position);
        _phase = GesturePhase.idle;
      case GesturePhase.swiping:
        _closeSwitcher();
        _phase = GesturePhase.idle;
      case GesturePhase.pinching:
      case GesturePhase.finished:
      case GesturePhase.idle:
        _phase = GesturePhase.idle;
      case GesturePhase.dragLocked:
        break;
    }
    swipeFingers = 0;
    swipeDirection = Offset.zero;
  }

  void _maybeTap(Duration time, Offset position) {
    final fingers = _maxFingers;
    final duration = time - _sequenceStart;
    // More fingers take longer to land and lift together.
    final limit = switch (fingers) {
      <= 1 => config.tapTimeout,
      2 => config.tapTimeout + const Duration(milliseconds: 100),
      _ => config.tapTimeout + const Duration(milliseconds: 200),
    };

    if (_buttonHeld) {
      // A tap during drag lock drops what is being dragged.
      _release();
      _phase = GesturePhase.idle;
      sink.feedback(GestureFeedback(FeedbackKind.dragEnd, position));
      return;
    }
    if (_committed ||
        _suppressTap ||
        !config.tapToClick ||
        config.pointerOnly) {
      return;
    }
    if (duration > limit) return;

    switch (fingers) {
      case 1:
        sink.click(proto.MouseButton.left);
        _lastTapAt = time;
        _lastTapPosition = position;
      case 2:
        sink.click(proto.MouseButton.right);
      case 3:
        sink.click(proto.MouseButton.middle);
      case >= 4:
        final action = config.fourTap;
        if (action == null) return;
        sink.action(action);
      default:
        return;
    }
    sink.feedback(
      GestureFeedback(FeedbackKind.tap, position, fingers: fingers),
    );
  }

  // -------------------------------------------------------------------------
  // Deciding what the fingers are doing
  // -------------------------------------------------------------------------

  void _classify(List<TouchPoint> active, Offset centroid, Duration time) {
    // Phones lose contacts: a finger of a three-finger swipe that slips off
    // before the swipe is recognised still counts.
    final n = active.length >= 2
        ? math.max(active.length, _maxFingers)
        : active.length;
    final held = time - _sequenceStart;

    if (n == 1 || config.pointerOnly) {
      // Once a finger has been down longer than a tap, every movement is
      // deliberate, so precise slow motion starts at once.
      final slop = held > config.tapTimeout ? 2.0 : config.tapSlop;
      if (active.first.travel <= slop && !config.pointerOnly) return;
      _commit();
      if (config.pointerOnly) {
        _phase = GesturePhase.pointing;
      } else if (_buttonHeld) {
        // Resuming a locked drag.
        _phase = GesturePhase.dragging;
      } else if (_tapDragArmed || _dragArmed) {
        _beginDrag(active.first.position);
      } else {
        _phase = GesturePhase.pointing;
      }
      // The distance covered while deciding counts; a quick flick should not
      // lose its first few pixels.
      _emitMove(_undecidedTravel, time);
      return;
    }

    // Measured since this set of fingers formed, so fingers that moved
    // before a late one landed do not decide the gesture on their own.
    if (time - _lastLandedAt < _settle) return;
    final slop = n >= 3 ? config.tapSlop * 1.5 : config.tapSlop;
    if (active.every((c) => (c.position - c.setStart).distance <= slop)) {
      return;
    }
    _commit();

    if (n == 2) {
      final translation = centroid - _setStartCentroid;
      final spreadChange = (_spread(active) - _setStartSpread).abs();
      if (spreadChange > translation.distance * 1.2 &&
          spreadChange > config.tapSlop) {
        _phase = GesturePhase.pinching;
        sink.feedback(
          GestureFeedback(FeedbackKind.pinchStart, centroid, fingers: 2),
        );
        // Zoom by everything spread so far, not just from here on.
        _lastSpread = _setStartSpread;
        _pinch(active);
        return;
      }

      final edge =
          config.edgeSwipe &&
          padSize.width > 0 &&
          active.every(
            (c) =>
                c.start.dx < _edgeBand ||
                c.start.dx > padSize.width - _edgeBand,
          );
      if (edge && translation.dx.abs() > translation.dy.abs()) {
        _startSwipe(2, centroid, HorizontalSwipe.backForward);
        _swipe(centroid);
        return;
      }

      _phase = GesturePhase.scrolling;
      _scrollAxis = translation.dy.abs() > translation.dx.abs() * 2
          ? _Axis.vertical
          : translation.dx.abs() > translation.dy.abs() * 2
          ? _Axis.horizontal
          : _Axis.free;
      _scrollSamples.clear();
      sink.feedback(
        GestureFeedback(FeedbackKind.scrollStart, centroid, fingers: 2),
      );
      _scroll(translation, centroid, time);
      return;
    }

    if (n == 3 && config.threeFingerDrag) {
      _dragFromThreeFingers = true;
      _beginDrag(centroid);
      _emitMove(centroid - _setStartCentroid, time);
      return;
    }

    _startSwipe(
      n,
      _setStartCentroid,
      n == 3 ? config.threeHorizontal : config.fourHorizontal,
    );
    _swipe(centroid);
  }

  void _commit() {
    _committed = true;
    _longPressTimer?.cancel();
  }

  // -------------------------------------------------------------------------
  // Pointing and dragging
  // -------------------------------------------------------------------------

  void _point(Offset delta, Duration time) {
    if (delta == Offset.zero) return;
    if (delta.distance < _jitterPixels) {
      // Hold the small movement back briefly; if the finger is about to lift,
      // it is the wobble of lifting and should not move the cursor.
      _emitMove(_held, _heldAt);
      _held = delta;
      _heldAt = time;
      _heldTimer?.cancel();
      _heldTimer = Timer(_jitterHold, _flushHeld);
      return;
    }
    _heldTimer?.cancel();
    final total = _held + delta;
    _held = Offset.zero;
    _emitMove(total, time);
  }

  void _flushHeld() {
    _heldTimer = null;
    if (_held == Offset.zero) return;
    _emitMove(_held, _heldAt);
    _held = Offset.zero;
  }

  /// On lift, a movement held back within the last moment is the lift itself.
  void _discardHeld({Duration? ifRecentAt}) {
    _heldTimer?.cancel();
    _heldTimer = null;
    if (ifRecentAt != null && ifRecentAt - _heldAt > _jitterHold) {
      _emitMove(_held, _heldAt);
    }
    _held = Offset.zero;
  }

  void _emitMove(Offset delta, Duration at) {
    if (delta == Offset.zero) return;
    final speed = config.pointerSpeed;
    sink.move(delta.dx * speed, delta.dy * speed, at);
  }

  void _armLongPress() {
    _longPressTimer?.cancel();
    if (!config.longPressDrag || config.pointerOnly) return;
    if (_phase != GesturePhase.undecided || _active.length != 1) return;
    _longPressTimer = Timer(config.longPressDelay, () {
      final active = _active;
      if (_phase != GesturePhase.undecided || active.length != 1) return;
      if (active.first.travel > config.tapSlop || _buttonHeld) return;
      _commit();
      _dragArmed = true;
      sink.feedback(
        GestureFeedback(FeedbackKind.dragStart, active.first.position),
      );
      _changed();
    });
  }

  void _beginDrag(Offset at) {
    _phase = GesturePhase.dragging;
    final announced = _dragArmed;
    _dragArmed = false;
    if (!_buttonHeld) {
      _buttonHeld = true;
      sink.button(proto.MouseButton.left, pressed: true);
    }
    if (!announced) sink.feedback(GestureFeedback(FeedbackKind.dragStart, at));
  }

  /// True once a long press has armed a drag that has not started moving.
  bool get dragArmed => _dragArmed;

  void _endDrag(Offset at) {
    if (_dragFromThreeFingers) {
      // A short grace period lets three fingers lift and land again to carry
      // on dragging over a long distance.
      _phase = GesturePhase.dragLocked;
      _releaseTimer?.cancel();
      _releaseTimer = Timer(_threeFingerDragGrace, () {
        _release();
        sink.feedback(GestureFeedback(FeedbackKind.dragEnd, at));
        _phase = GesturePhase.idle;
        _changed();
      });
      return;
    }
    if (config.dragLock) {
      _phase = GesturePhase.dragLocked;
      sink.feedback(GestureFeedback(FeedbackKind.dragLocked, at));
      _releaseTimer?.cancel();
      _releaseTimer = Timer(_dragLockTimeout, () {
        if (_phase != GesturePhase.dragLocked) return;
        _release();
        sink.feedback(GestureFeedback(FeedbackKind.dragEnd, at));
        _phase = GesturePhase.idle;
        _changed();
      });
      return;
    }
    _release();
    sink.feedback(GestureFeedback(FeedbackKind.dragEnd, at));
    _phase = GesturePhase.idle;
  }

  void _release() {
    _releaseTimer?.cancel();
    _dragFromThreeFingers = false;
    if (!_buttonHeld) return;
    _buttonHeld = false;
    sink.button(proto.MouseButton.left, pressed: false);
  }

  // -------------------------------------------------------------------------
  // Scrolling and momentum
  // -------------------------------------------------------------------------

  void _scroll(Offset delta, Offset centroid, Duration time) {
    final d = switch (_scrollAxis) {
      _Axis.vertical => Offset(0, delta.dy),
      _Axis.horizontal => Offset(delta.dx, 0),
      _Axis.free => delta,
    };
    _scrollSamples.add((time, centroid));
    // Only the last moment matters for the fling speed.
    while (_scrollSamples.length > 2 &&
        time - _scrollSamples.first.$1 > const Duration(milliseconds: 90)) {
      _scrollSamples.removeAt(0);
    }
    if (d != Offset.zero) sink.scroll(d.dx, d.dy, time);
  }

  void _endScroll(Duration time, Offset at) {
    _phase = GesturePhase.finished;
    if (!config.momentum || _scrollSamples.length < 2) return;
    final (t0, p0) = _scrollSamples.first;
    final (t1, p1) = _scrollSamples.last;
    // A pause before lifting means the user stopped on purpose.
    if (time - t1 > const Duration(milliseconds: 60)) return;
    final ms = (t1 - t0).inMicroseconds / 1000;
    if (ms <= 0) return;
    var v = (p1 - p0) / ms;
    v = switch (_scrollAxis) {
      _Axis.vertical => Offset(0, v.dy),
      _Axis.horizontal => Offset(v.dx, 0),
      _Axis.free => v,
    };
    if (v.distance < _momentumMinSpeed) return;
    _startMomentum(v);
  }

  void _startMomentum(Offset velocity) {
    _momentumVelocity = velocity;
    var at = _lastTime;
    final frameMs = _momentumFrame.inMicroseconds / 1000;
    _momentumTimer = Timer.periodic(_momentumFrame, (timer) {
      at += _momentumFrame;
      final step = _momentumVelocity * frameMs;
      sink.scroll(step.dx, step.dy, at);
      _momentumVelocity = _momentumVelocity * _momentumFriction;
      if (_momentumVelocity.distance < _momentumStopSpeed) _stopMomentum();
    });
  }

  void _stopMomentum({bool feedback = false, Offset at = Offset.zero}) {
    final timer = _momentumTimer;
    if (timer == null) return;
    timer.cancel();
    _momentumTimer = null;
    _momentumVelocity = Offset.zero;
    if (feedback) sink.feedback(GestureFeedback(FeedbackKind.momentumStop, at));
  }

  bool get coasting => _momentumTimer != null;

  // -------------------------------------------------------------------------
  // Pinching
  // -------------------------------------------------------------------------

  void _pinch(List<TouchPoint> active) {
    final spread = _spread(active);
    if (_lastSpread > 0 && spread > 0) {
      final notches = math.log(spread / _lastSpread) * _zoomGain;
      if (notches.isFinite && notches != 0) sink.zoom(notches);
    }
    _lastSpread = spread;
  }

  // -------------------------------------------------------------------------
  // Swiping
  // -------------------------------------------------------------------------

  void _startSwipe(int fingers, Offset start, HorizontalSwipe mode) {
    _phase = GesturePhase.swiping;
    swipeFingers = fingers;
    swipeDirection = Offset.zero;
    _swipeStart = start;
    _swipeFired = false;
    _swipeMode = mode;
    _swipeAxis = _Axis.free;
  }

  void _swipe(Offset centroid) {
    final travel = centroid - _swipeStart;

    if (_swipeAxis == _Axis.free) {
      if (travel.distance < _swipeSlop) return;
      _swipeAxis = travel.dx.abs() > travel.dy.abs()
          ? _Axis.horizontal
          : _Axis.vertical;
      if (_swipeAxis == _Axis.horizontal &&
          _swipeMode == HorizontalSwipe.appSwitcher) {
        _openSwitcher(centroid);
        // Step from where the swipe crossed the slop, so travel covered
        // before it was recognised still counts.
        _switcherAnchor = _swipeStart.dx + _swipeSlop * travel.dx.sign;
      }
    }

    if (_swipeAxis == _Axis.vertical) {
      swipeDirection = Offset(0, travel.dy.sign);
      if (_swipeFired || travel.dy.abs() < _swipeTrigger) return;
      final up = travel.dy < 0;
      final action = swipeFingers >= 4
          ? (up ? config.fourUp : config.fourDown)
          : swipeFingers == 3
          ? (up ? config.threeUp : config.threeDown)
          : null;
      _fire(action, centroid);
      return;
    }

    swipeDirection = Offset(travel.dx.sign, 0);
    if (_switcherOpen) {
      // One step through the switcher per stretch of travel, in either
      // direction, for as long as the fingers stay down.
      while (centroid.dx - _switcherAnchor >= _switcherStep) {
        _switcherAnchor += _switcherStep;
        sink.action(proto.GestureAction.switcherNext);
        sink.feedback(
          GestureFeedback(
            FeedbackKind.swipeStep,
            centroid,
            fingers: swipeFingers,
          ),
        );
      }
      while (_switcherAnchor - centroid.dx >= _switcherStep) {
        _switcherAnchor -= _switcherStep;
        sink.action(proto.GestureAction.switcherPrevious);
        sink.feedback(
          GestureFeedback(
            FeedbackKind.swipeStep,
            centroid,
            fingers: swipeFingers,
          ),
        );
      }
      return;
    }

    if (_swipeFired || travel.dx.abs() < _swipeTrigger) return;
    final left = travel.dx < 0;
    _fire(switch (_swipeMode) {
      // Content follows the fingers: swiping left brings in the desktop on
      // the right.
      HorizontalSwipe.desktops =>
        left
            ? proto.GestureAction.nextDesktop
            : proto.GestureAction.previousDesktop,
      HorizontalSwipe.backForward =>
        left ? proto.GestureAction.forward : proto.GestureAction.back,
      HorizontalSwipe.snap =>
        left ? proto.GestureAction.snapLeft : proto.GestureAction.snapRight,
      HorizontalSwipe.appSwitcher || HorizontalSwipe.none => null,
    }, centroid);
  }

  void _fire(proto.GestureAction? action, Offset at) {
    _swipeFired = true;
    if (action == null) return;
    sink.action(action);
    sink.feedback(
      GestureFeedback(
        FeedbackKind.swipeAction,
        at,
        fingers: swipeFingers,
        action: action,
      ),
    );
  }

  void _openSwitcher(Offset centroid) {
    _switcherOpen = true;
    _switcherAnchor = centroid.dx;
    sink.action(proto.GestureAction.switcherOpen);
    sink.feedback(
      GestureFeedback(
        FeedbackKind.swipeAction,
        centroid,
        fingers: swipeFingers,
        action: proto.GestureAction.switcherOpen,
      ),
    );
  }

  void _closeSwitcher({bool cancel = false}) {
    if (!_switcherOpen) return;
    _switcherOpen = false;
    sink.action(
      cancel
          ? proto.GestureAction.switcherCancel
          : proto.GestureAction.switcherClose,
    );
  }

  // -------------------------------------------------------------------------
  // Helpers
  // -------------------------------------------------------------------------

  List<TouchPoint> get _active => [
    for (final c in _contacts.values)
      if (c.active) c,
  ];

  void _reanchor() {
    final active = _active;
    final hadAnchor = _anchorIds.isNotEmpty;
    final previous = _anchor;
    _anchorIds = {for (final c in active) c.id};
    _anchor = active.isEmpty ? Offset.zero : _centroid(active);
    for (final c in active) {
      c.setStart = c.position;
    }
    _setStartCentroid = _anchor;
    _setStartSpread = _spread(active);
    _lastSpread = _setStartSpread;
    if (active.isEmpty || !hadAnchor) return;
    // A finger landing or lifting moves the centre without the hand moving.
    // Shift the swipe's reference points by that jump, so progress made so
    // far is kept rather than starting over.
    final jump = _anchor - previous;
    if (_phase == GesturePhase.swiping) _swipeStart += jump;
    if (_switcherOpen) _switcherAnchor += jump.dx;
  }

  bool _canJoin(Duration time) =>
      !_buttonHeld &&
      !_dragArmed &&
      !config.pointerOnly &&
      time - _sequenceStart <= _joinWindow &&
      (_phase == GesturePhase.pointing ||
          _phase == GesturePhase.scrolling ||
          _phase == GesturePhase.pinching);

  static Offset _centroid(List<TouchPoint> points) {
    var sum = Offset.zero;
    for (final p in points) {
      sum += p.position;
    }
    return sum / points.length.toDouble();
  }

  static double _spread(List<TouchPoint> points) {
    if (points.length < 2) return 0;
    final c = _centroid(points);
    var sum = 0.0;
    for (final p in points) {
      sum += (p.position - c).distance;
    }
    return sum / points.length;
  }

  static bool _sameIds(Set<int> a, Set<int> b) =>
      a.length == b.length && a.containsAll(b);

  void _cancelTimers() {
    _longPressTimer?.cancel();
    _releaseTimer?.cancel();
    _heldTimer?.cancel();
  }

  void _changed() => onChanged?.call();
}

enum _Axis { free, vertical, horizontal }

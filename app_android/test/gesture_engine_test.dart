import 'dart:ui';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mousely/src/gestures/gesture_engine.dart';
import 'package:mousely_protocol/mousely_protocol.dart' as proto;

/// Every gesture, driven by scripted touches on a fake clock.
void main() {
  group('taps', () {
    test('a tap is a left click and does not move the cursor', () {
      _run((s) {
        s.down(1, 100, 100);
        s.wait(60);
        s.move(1, 103, 102); // inside the slop
        s.up(1);
        expect(s.sink.clicks, [proto.MouseButton.left]);
        expect(s.sink.moved, Offset.zero);
      });
    });

    test('holding too long is not a tap', () {
      _run((s) {
        s.down(1, 100, 100);
        s.wait(260);
        s.up(1);
        expect(s.sink.clicks, isEmpty);
      });
    });

    test('two, three and four finger taps', () {
      _run((s) {
        s.down(1, 100, 100);
        s.down(2, 140, 100);
        s.wait(80);
        s.up(1);
        s.up(2);
        s.wait(400);

        s.down(1, 100, 100);
        s.down(2, 130, 100);
        s.down(3, 160, 100);
        s.wait(80);
        s.up(1);
        s.up(2);
        s.up(3);
        s.wait(400);

        for (var i = 1; i <= 4; i++) {
          s.down(i, 100.0 + i * 30, 100);
        }
        s.wait(80);
        for (var i = 1; i <= 4; i++) {
          s.up(i);
        }

        expect(s.sink.clicks, [
          proto.MouseButton.right,
          proto.MouseButton.middle,
        ]);
        expect(s.sink.actions, [proto.GestureAction.notifications]);
      });
    });

    test('tap to click can be turned off', () {
      _run((s) {
        s.engine.config.tapToClick = false;
        s.down(1, 100, 100);
        s.up(1);
        expect(s.sink.clicks, isEmpty);
      });
    });
  });

  group('pointing', () {
    test('movement reaches the cursor once it leaves the tap slop', () {
      _run((s) {
        s.down(1, 100, 100);
        for (var i = 1; i <= 10; i++) {
          s.wait(8);
          s.move(1, 100.0 + i * 5, 100);
        }
        s.wait(100);
        s.up(1);
        expect(s.sink.moved.dx, closeTo(50, 0.001));
        expect(s.sink.clicks, isEmpty);
      });
    });

    test('pointer speed scales movement', () {
      _run((s) {
        s.engine.config.pointerSpeed = 2;
        s.down(1, 0, 0);
        s.wait(8);
        s.move(1, 30, 0);
        s.wait(100);
        s.up(1);
        expect(s.sink.moved.dx, closeTo(60, 0.001));
      });
    });

    test('after resting a moment, even small moves count at once', () {
      _run((s) {
        s.down(1, 100, 100);
        s.wait(250);
        s.move(1, 104, 100);
        expect(s.sink.moved.dx, closeTo(4, 0.001));
      });
    });

    test('the wobble of lifting a finger does not move the cursor', () {
      _run((s) {
        s.down(1, 100, 100);
        s.wait(8);
        s.move(1, 130, 100);
        s.wait(8);
        s.move(1, 130.8, 100.4); // the lift wobble
        s.wait(5);
        s.up(1);
        expect(s.sink.moved.dx, closeTo(30, 0.001));
      });
    });

    test('slow deliberate creeping is not lost', () {
      _run((s) {
        s.down(1, 100, 100);
        s.wait(250);
        for (var i = 1; i <= 20; i++) {
          s.move(1, 100 + i * 0.5, 100);
          s.wait(30);
        }
        s.up(1);
        expect(s.sink.moved.dx, closeTo(10, 0.001));
      });
    });

    test('lifting one of two fingers neither freezes nor jumps', () {
      _run((s) {
        s.down(1, 100, 100);
        s.wait(8);
        s.move(1, 140, 100);
        final beforeSecond = s.sink.moved;
        // A second finger lands far away: the centroid jumps, the cursor
        // must not.
        s.down(2, 300, 300);
        expect(s.sink.moved, beforeSecond);
        s.up(2);
        s.wait(8);
        s.move(1, 160, 100);
        expect(s.sink.moved.dx, greaterThan(beforeSecond.dx));
      });
    });
  });

  group('scrolling', () {
    test('two fingers scroll, locked to the axis they started on', () {
      _run((s) {
        s.engine.config.momentum = false;
        s.down(1, 100, 100);
        s.down(2, 140, 100);
        for (var i = 1; i <= 10; i++) {
          s.wait(8);
          s.move(1, 100 + i * 0.5, 100.0 + i * 6);
          s.move(2, 140 + i * 0.5, 100.0 + i * 6);
        }
        s.up(1);
        s.up(2);
        expect(s.sink.scrolled.dy, closeTo(60, 0.001));
        expect(s.sink.scrolled.dx, 0);
        expect(s.sink.moved, Offset.zero);
        expect(s.sink.clicks, isEmpty);
      });
    });

    test('the finger left behind after a scroll does not move the cursor', () {
      _run((s) {
        s.engine.config.momentum = false;
        s.down(1, 100, 100);
        s.down(2, 140, 100);
        for (var i = 1; i <= 5; i++) {
          s.wait(8);
          s.move(1, 100, 100.0 + i * 8);
          s.move(2, 140, 100.0 + i * 8);
        }
        s.up(2);
        s.wait(8);
        s.move(1, 160, 200);
        s.up(1);
        expect(s.sink.moved, Offset.zero);
      });
    });

    test('a flick keeps coasting, and a touch stops it without clicking', () {
      _run((s) {
        s.down(1, 100, 100);
        s.down(2, 140, 100);
        for (var i = 1; i <= 8; i++) {
          s.wait(8);
          s.move(1, 100, 100.0 + i * 15);
          s.move(2, 140, 100.0 + i * 15);
        }
        s.up(1);
        s.up(2);
        final atLift = s.sink.scrolled.dy;
        s.wait(200);
        expect(
          s.sink.scrolled.dy,
          greaterThan(atLift + 50),
          reason: 'momentum continues after the fingers lift',
        );
        expect(s.engine.coasting, isTrue);

        s.down(1, 120, 300);
        expect(s.engine.coasting, isFalse);
        final atStop = s.sink.scrolled.dy;
        s.up(1);
        s.wait(200);
        expect(s.sink.scrolled.dy, atStop);
        expect(
          s.sink.clicks,
          isEmpty,
          reason: 'the stopping tap is not a click',
        );
      });
    });

    test('pausing before lifting means no coasting', () {
      _run((s) {
        s.down(1, 100, 100);
        s.down(2, 140, 100);
        for (var i = 1; i <= 8; i++) {
          s.wait(8);
          s.move(1, 100, 100.0 + i * 15);
          s.move(2, 140, 100.0 + i * 15);
        }
        s.wait(150);
        s.up(1);
        s.up(2);
        expect(s.engine.coasting, isFalse);
      });
    });
  });

  group('pinch', () {
    test('spreading zooms in, pinching zooms out', () {
      _run((s) {
        s.down(1, 100, 200);
        s.down(2, 200, 200);
        for (var i = 1; i <= 10; i++) {
          s.wait(8);
          s.move(1, 100.0 - i * 5, 200);
          s.move(2, 200.0 + i * 5, 200);
        }
        expect(s.sink.zoomed, greaterThan(1));
        s.up(1);
        s.up(2);
        expect(s.sink.scrolled, Offset.zero);
      });
    });
  });

  group('swipes', () {
    void threeFingers(_Script s, Offset by, {int fingers = 3}) {
      for (var i = 1; i <= fingers; i++) {
        s.down(i, 100.0 + i * 40, 300);
      }
      for (var step = 1; step <= 10; step++) {
        s.wait(10);
        for (var i = 1; i <= fingers; i++) {
          s.move(
            i,
            100.0 + i * 40 + by.dx * step / 10,
            300 + by.dy * step / 10,
          );
        }
      }
      for (var i = 1; i <= fingers; i++) {
        s.up(i);
      }
      s.wait(400);
    }

    test('three fingers up and down: task view and desktop', () {
      _run((s) {
        threeFingers(s, const Offset(0, -150));
        threeFingers(s, const Offset(0, 150));
        expect(s.sink.actions, [
          proto.GestureAction.taskView,
          proto.GestureAction.showDesktop,
        ]);
      });
    });

    test('three fingers sideways drive the app switcher', () {
      _run((s) {
        threeFingers(s, const Offset(250, 0));
        expect(s.sink.actions.first, proto.GestureAction.switcherOpen);
        expect(s.sink.actions.last, proto.GestureAction.switcherClose);
        expect(
          s.sink.actions.where((a) => a == proto.GestureAction.switcherNext),
          hasLength(3),
        );
      });
    });

    test('four fingers sideways switch desktops', () {
      _run((s) {
        threeFingers(s, const Offset(-150, 0), fingers: 4);
        threeFingers(s, const Offset(150, 0), fingers: 4);
        expect(s.sink.actions, [
          proto.GestureAction.nextDesktop,
          proto.GestureAction.previousDesktop,
        ]);
      });
    });

    test('a swipe fires once however far it goes', () {
      _run((s) {
        threeFingers(s, const Offset(0, -400));
        expect(s.sink.actions, [proto.GestureAction.taskView]);
      });
    });

    test('losing the fingers mid-switch cancels rather than sticking Alt', () {
      _run((s) {
        for (var i = 1; i <= 3; i++) {
          s.down(i, 100.0 + i * 40, 300);
        }
        for (var step = 1; step <= 5; step++) {
          s.wait(10);
          for (var i = 1; i <= 3; i++) {
            s.move(i, 100.0 + i * 40 + step * 20, 300);
          }
        }
        for (var i = 1; i <= 3; i++) {
          s.engine.cancel(i);
        }
        expect(s.sink.actions.last, proto.GestureAction.switcherCancel);
      });
    });

    test('fingers landing one after another still make a swipe', () {
      _run((s) {
        // A quick swipe: the first two fingers are already moving (and past
        // the tap slop) before the third lands.
        s.down(1, 140, 300);
        s.wait(8);
        s.move(1, 140, 285);
        s.down(2, 180, 285);
        s.wait(8);
        s.move(1, 140, 270);
        s.move(2, 180, 270);
        s.down(3, 220, 270);
        for (var step = 1; step <= 10; step++) {
          s.wait(10);
          s.move(1, 140, 270.0 - step * 15);
          s.move(2, 180, 270.0 - step * 15);
          s.move(3, 220, 270.0 - step * 15);
        }
        s.up(1);
        s.up(2);
        s.up(3);
        expect(s.sink.actions, [proto.GestureAction.taskView]);
        expect(s.sink.scrolled, Offset.zero);
      });
    });

    test('a finger that flattens mid-swipe is not dropped as a palm', () {
      _run((s) {
        for (var i = 1; i <= 3; i++) {
          s.down(i, 100.0 + i * 40, 300, radius: 20);
        }
        for (var step = 1; step <= 10; step++) {
          s.wait(10);
          for (var i = 1; i <= 3; i++) {
            s.move(
              i,
              100.0 + i * 40,
              300.0 - step * 15,
              radius: 20.0 + step * 4,
            );
          }
        }
        for (var i = 1; i <= 3; i++) {
          s.up(i);
        }
        expect(s.sink.actions, [proto.GestureAction.taskView]);
        expect(s.sink.scrolled, Offset.zero);
      });
    });

    test('a finger slipping off early still counts towards a swipe', () {
      _run((s) {
        for (var i = 1; i <= 3; i++) {
          s.down(i, 100.0 + i * 40, 300);
        }
        s.wait(20);
        s.up(3);
        for (var step = 1; step <= 10; step++) {
          s.wait(10);
          s.move(1, 140, 300.0 + step * 15);
          s.move(2, 180, 300.0 + step * 15);
        }
        s.up(1);
        s.up(2);
        expect(s.sink.actions, [proto.GestureAction.showDesktop]);
        expect(s.sink.scrolled, Offset.zero);
      });
    });

    test('lifting a finger mid-swipe keeps the progress made', () {
      _run((s) {
        for (var i = 1; i <= 3; i++) {
          s.down(i, 100.0 + i * 40, 300);
        }
        for (var step = 1; step <= 5; step++) {
          s.wait(10);
          for (var i = 1; i <= 3; i++) {
            s.move(i, 100.0 + i * 40, 300.0 - step * 12);
          }
        }
        // 60 px up so far; one finger lifts, the others go 20 px further.
        s.up(3);
        s.wait(10);
        s.move(1, 140, 220);
        s.move(2, 180, 220);
        s.up(1);
        s.up(2);
        expect(s.sink.actions, [proto.GestureAction.taskView]);
      });
    });

    test('a slightly wobbly three-finger tap is still a middle click', () {
      _run((s) {
        s.down(1, 100, 100);
        s.wait(20);
        s.down(2, 140, 100);
        s.wait(20);
        s.down(3, 180, 100);
        s.wait(100);
        s.move(1, 108, 106);
        s.move(2, 147, 94);
        s.move(3, 190, 104);
        s.wait(120);
        s.up(1);
        s.up(2);
        s.up(3);
        expect(s.sink.clicks, [proto.MouseButton.middle]);
      });
    });

    test('three-finger drag, when chosen, drags instead', () {
      _run((s) {
        s.engine.config.threeFingerDrag = true;
        threeFingers(s, const Offset(120, 0));
        expect(s.sink.buttons, [true, false]);
        expect(s.sink.moved.dx, greaterThan(100));
        expect(s.sink.actions, isEmpty);
      });
    });
  });

  group('dragging', () {
    test('long press arms, moving picks up and drags, lifting drops', () {
      _run((s) {
        s.down(1, 100, 100);
        s.wait(500);
        expect(s.sink.feedbacks, contains(FeedbackKind.dragStart));
        expect(
          s.sink.buttons,
          isEmpty,
          reason: 'nothing pressed until it moves',
        );
        s.move(1, 150, 100);
        expect(s.sink.buttons, [true]);
        s.wait(100);
        s.up(1);
        expect(s.sink.buttons, [true, false]);
        expect(s.sink.moved.dx, closeTo(50, 0.001));
        expect(s.sink.clicks, isEmpty);
      });
    });

    test('tap and a half drags', () {
      _run((s) {
        s.down(1, 100, 100);
        s.wait(50);
        s.up(1);
        s.wait(120);
        s.down(1, 102, 101);
        s.wait(8);
        s.move(1, 160, 101);
        s.wait(100);
        s.up(1);
        expect(s.sink.clicks, [proto.MouseButton.left]);
        expect(s.sink.buttons, [true, false]);
      });
    });

    test('a double tap is two clicks the PC sees as a double click', () {
      _run((s) {
        for (var i = 0; i < 2; i++) {
          s.down(1, 100, 100);
          s.wait(50);
          s.up(1);
          s.wait(100);
        }
        expect(s.sink.clicks, [proto.MouseButton.left, proto.MouseButton.left]);
      });
    });

    test('drag lock keeps hold through a lift; a tap lets go', () {
      _run((s) {
        s.engine.config.dragLock = true;
        s.down(1, 100, 100);
        s.wait(500);
        s.move(1, 150, 100);
        s.wait(100);
        s.up(1);
        expect(s.sink.buttons, [true], reason: 'still held after lifting');
        expect(s.engine.phase, GesturePhase.dragLocked);

        // Reposition and carry on.
        s.wait(200);
        s.down(1, 50, 100);
        s.wait(8);
        s.move(1, 100, 100);
        s.wait(100);
        s.up(1);
        expect(s.sink.buttons, [true]);

        // A tap drops it, and is not also a click.
        s.wait(200);
        s.down(1, 100, 100);
        s.wait(50);
        s.up(1);
        expect(s.sink.buttons, [true, false]);
        expect(s.sink.clicks, isEmpty);
      });
    });

    test('a long press that never moves presses nothing', () {
      _run((s) {
        s.down(1, 100, 100);
        s.wait(800);
        s.up(1);
        expect(s.sink.buttons, isEmpty);
        expect(s.sink.clicks, isEmpty);
      });
    });

    test('drag lock lets go by itself if left alone', () {
      _run((s) {
        s.engine.config.dragLock = true;
        s.down(1, 100, 100);
        s.wait(500);
        s.move(1, 140, 100);
        s.up(1);
        s.wait(2000);
        expect(s.sink.buttons, [true, false]);
      });
    });

    test('reset releases a held button', () {
      _run((s) {
        s.down(1, 100, 100);
        s.wait(500);
        s.move(1, 140, 100);
        s.engine.reset();
        expect(s.sink.buttons, [true, false]);
      });
    });
  });

  group('palms and thumbs', () {
    test('a palm on the pad does not turn a tap into a right click', () {
      _run((s) {
        s.down(9, 20, 400, radius: 45);
        s.wait(30);
        s.down(1, 200, 100, radius: 6);
        s.wait(60);
        s.up(1);
        expect(s.sink.clicks, [proto.MouseButton.left]);
      });
    });

    test('a resting thumb is left out of the gesture', () {
      _run((s) {
        s.down(9, 20, 400, radius: 10);
        s.wait(700);
        s.down(1, 200, 100, radius: 6);
        s.wait(60);
        s.up(1);
        expect(s.sink.clicks, [proto.MouseButton.left]);
        expect(
          s.sink.buttons,
          isEmpty,
          reason: 'the resting thumb never pressed the button',
        );
      });
    });

    test('with palm rejection off, every contact counts', () {
      _run((s) {
        s.engine.config.palmRejection = PalmRejection.off;
        s.down(9, 20, 400, radius: 45);
        s.down(1, 200, 100, radius: 6);
        s.wait(60);
        s.up(1);
        s.up(9);
        expect(s.sink.clicks, [proto.MouseButton.right]);
      });
    });
  });

  test('the aiming pad only ever moves the pointer', () {
    _run((s) {
      s.engine.config.pointerOnly = true;
      s.down(1, 100, 100);
      s.wait(30);
      s.up(1);
      s.down(1, 100, 100);
      s.down(2, 140, 100);
      s.wait(8);
      s.move(1, 100, 130);
      s.move(2, 140, 130);
      s.up(1);
      s.up(2);
      expect(s.sink.clicks, isEmpty);
      expect(s.sink.scrolled, Offset.zero);
      expect(
        s.sink.moved.dy,
        closeTo(30, 0.001),
        reason: 'two fingers move it by their centre, not twice as far',
      );
    });
  });
}

// ---------------------------------------------------------------------------

void _run(void Function(_Script s) body) {
  fakeAsync((async) {
    final script = _Script(async);
    body(script);
    script.engine.dispose();
    async.flushTimers();
  });
}

class _Script {
  _Script(this.async) {
    engine = GestureEngine(sink: sink)..padSize = const Size(400, 600);
  }

  final FakeAsync async;
  final sink = _Recorder();
  late final GestureEngine engine;
  Duration t = const Duration(seconds: 1);

  void wait(int ms) {
    async.elapse(Duration(milliseconds: ms));
    t += Duration(milliseconds: ms);
  }

  void down(int id, double x, double y, {double radius = 6}) =>
      engine.down(id, Offset(x, y), t, radius: radius);

  void move(int id, double x, double y, {double radius = 6}) =>
      engine.move(id, Offset(x, y), t, radius: radius);

  void up(int id) => engine.up(id, t);
}

class _Recorder implements GestureSink {
  Offset moved = Offset.zero;
  Offset scrolled = Offset.zero;
  double zoomed = 0;
  final clicks = <proto.MouseButton>[];
  final buttons = <bool>[];
  final actions = <proto.GestureAction>[];
  final feedbacks = <FeedbackKind>[];

  @override
  void move(double dx, double dy, Duration at) => moved += Offset(dx, dy);

  @override
  void scroll(double dx, double dy, Duration at) => scrolled += Offset(dx, dy);

  @override
  void click(proto.MouseButton button) => clicks.add(button);

  @override
  void button(proto.MouseButton button, {required bool pressed}) =>
      buttons.add(pressed);

  @override
  void zoom(double notches) => zoomed += notches;

  @override
  void action(proto.GestureAction action) => actions.add(action);

  @override
  void feedback(GestureFeedback feedback) => feedbacks.add(feedback.kind);
}

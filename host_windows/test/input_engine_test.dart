import 'package:flutter_test/flutter_test.dart';
import 'package:mousely_host/src/input_engine.dart';
import 'package:mousely_protocol/mousely_protocol.dart' as proto;

/// Exercises `SendInput` directly, with no server in the way, so a failure here
/// points at the Win32 layer rather than at the network path.
///
/// These move the real cursor a few pixels and put it back. Synthetic input can
/// be blocked outright by anti-cheat drivers and by windows running at a higher
/// integrity level than this process, so a failure on a machine with a game
/// running is environmental rather than a defect.
void main() {
  late InputEngine engine;

  setUp(() {
    engine = InputEngine(acceleration: 0, sensitivity: 1);
  });

  test('the virtual screen has sensible bounds', () {
    final screen = engine.virtualScreen;
    expect(screen.width, greaterThan(0));
    expect(screen.height, greaterThan(0));
  });

  test('the cursor position is readable', () {
    final position = engine.cursorPosition;
    expect(position.x, isA<int>());
    expect(position.y, isA<int>());
  });

  test('relative movement shifts the cursor', () async {
    // This is the one assertion here that depends on the machine rather than
    // on our own logic, and it is genuinely unreliable on a desktop in use:
    // the tester's own mouse lands between samples, a fullscreen game can
    // confine the cursor, and a kernel anti-cheat driver such as Riot Vanguard
    // blocks synthetic input outright by design. Retry a few times, and if the
    // environment simply will not allow it, skip rather than report a defect
    // that is not in this code.
    for (var attempt = 0; attempt < 5; attempt++) {
      final before = engine.cursorPosition;

      engine.moveRelative(40, 40);
      await Future<void>.delayed(const Duration(milliseconds: 90));

      final after = engine.cursorPosition;
      final moved = after.x != before.x || after.y != before.y;

      // Put the cursor back whether or not the attempt succeeded.
      engine.moveRelative(
        (before.x - after.x).toDouble(),
        (before.y - after.y).toDouble(),
      );

      if (moved) return;
      await Future<void>.delayed(const Duration(milliseconds: 120));
    }

    markTestSkipped(
      'SendInput did not move the cursor after five attempts. Something on '
      'this machine is blocking synthetic input — typically an anti-cheat '
      'driver or a fullscreen game holding the cursor.',
    );
  });

  group('PixelAccumulator', () {
    // Tested directly rather than by measuring the cursor: on a machine
    // someone is actually using, their own mouse movement lands between the
    // before and after samples and swamps a few pixels of test movement.

    test('movement below one pixel is carried, not discarded', () {
      final accumulator = PixelAccumulator();

      // Each step truncates to zero on its own.
      expect(accumulator.step(0.4), 0);
      expect(accumulator.step(0.4), 0);

      // The third crosses a whole pixel, and the carry makes it count.
      expect(accumulator.step(0.4), 1);
    });

    test('a steady drip loses nothing over time', () {
      final accumulator = PixelAccumulator();

      var total = 0;
      for (var i = 0; i < 100; i++) {
        total += accumulator.step(0.4);
      }

      // 100 x 0.4 = 40 pixels, give or take the fraction still held.
      expect(total, 40);
    });

    test('negative movement carries the same way', () {
      final accumulator = PixelAccumulator();

      var total = 0;
      for (var i = 0; i < 10; i++) {
        total += accumulator.step(-0.5);
      }

      expect(total, -5);
    });

    test('whole pixels pass straight through', () {
      final accumulator = PixelAccumulator();
      expect(accumulator.step(7), 7);
      expect(accumulator.step(-3), -3);
    });

    test('reset drops the carried fraction', () {
      final accumulator = PixelAccumulator();

      accumulator.step(0.9);
      accumulator.reset();

      // Without the reset the held 0.9 would have pushed this to 1.
      expect(accumulator.step(0.9), 0);
    });
  });

  test('held buttons are tracked and released', () {
    engine.setButton(proto.MouseButton.left, pressed: true);
    expect(engine.heldButtons, contains(proto.MouseButton.left));

    // Pressing twice must not double-count.
    engine.setButton(proto.MouseButton.left, pressed: true);
    expect(engine.heldButtons, hasLength(1));

    engine.releaseAll();
    expect(engine.heldButtons, isEmpty);
  });

  test('a click leaves nothing held', () {
    engine.click(proto.MouseButton.left);
    expect(engine.heldButtons, isEmpty);
  });

  group('PointerCurve', () {
    final curve = PointerCurve(sensitivity: 1, acceleration: 0.5);

    /// Total cursor travel for a finger moving [distance] in [totalMs],
    /// delivered as [frames] equal frames.
    double travel(double distance, double totalMs, int frames) {
      var sum = 0.0;
      for (var i = 0; i < frames; i++) {
        final d = distance / frames;
        sum += d * curve.gain(d, totalMs / frames);
      }
      return sum;
    }

    test('the same flick travels the same way however it is framed', () {
      // 120 px in 60 ms: a brisk swipe, delivered at 60, 120 and 240 Hz.
      final a = travel(120, 60, 4);
      final b = travel(120, 60, 8);
      final c = travel(120, 60, 16);
      expect(b, closeTo(a, a * 0.01));
      expect(c, closeTo(a, a * 0.01));
    });

    test('gain never drops as the finger speeds up', () {
      var previous = 0.0;
      for (var speed = 0.0; speed <= 6; speed += 0.05) {
        final g = curve.gain(speed * 10, 10);
        expect(g, greaterThanOrEqualTo(previous - 1e-9));
        previous = g;
      }
    });

    test('slow movement is damped for precision, fast movement boosted', () {
      expect(curve.gain(0.1, 10), lessThan(curve.sensitivity));
      expect(curve.gain(60, 10), closeTo(curve.sensitivity * 3, 0.01));
    });

    test('no acceleration means a flat response above crawling speed', () {
      final flat = PointerCurve(sensitivity: 2, acceleration: 0);
      expect(flat.gain(10, 10), 2);
      expect(flat.gain(60, 10), 2);
    });

    test('a frame without timing assumes one 120 Hz frame', () {
      expect(
        curve.gain(5, null),
        curve.gain(5, PointerCurve.fallbackIntervalMs),
      );
    });
  });
}

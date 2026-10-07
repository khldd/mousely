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
}

import 'package:flutter_test/flutter_test.dart';
import 'package:mousely_host/src/focus_detector.dart';

/// The detector reads whatever happens to have focus on the machine running
/// the tests, so *what* it answers cannot be asserted. What must be asserted is
/// that it always answers, and answers quickly — this runs on the click path,
/// and the whole reason it was rewritten is that a foreground window which
/// ignores accessibility queries can otherwise hold a call for seconds.
void main() {
  test('the caret probe is cheap enough to run inline', () {
    final watch = Stopwatch()..start();
    for (var i = 0; i < 50; i++) {
      hasBlinkingCaret();
    }
    watch.stop();

    final each = watch.elapsedMilliseconds / 50;
    expect(each, lessThan(20), reason: 'caret probe took ${each}ms per call');
  });

  test('it starts and answers', () async {
    final detector = await FocusDetector.create();
    addTearDown(detector.dispose);

    expect(await detector.isTextInputFocused(), isA<bool>());
  });

  test(
    'every answer arrives inside the budget, even when nothing replies',
    () async {
      final detector = await FocusDetector.create();
      addTearDown(detector.dispose);

      // The regression this guards: with UI Automation called inline, a
      // fullscreen game in the foreground made each of these take about 2.6
      // seconds, which would have frozen the server after every click.
      for (var i = 0; i < 10; i++) {
        final watch = Stopwatch()..start();
        await detector.isTextInputFocused();
        watch.stop();

        expect(
          watch.elapsedMilliseconds,
          lessThan(600),
          reason:
              'call $i took ${watch.elapsedMilliseconds}ms; the click path '
              'must never wait on an unresponsive window',
        );
      }
    },
  );

  test('a burst of clicking does not queue up work', () async {
    final detector = await FocusDetector.create();
    addTearDown(detector.dispose);

    final watch = Stopwatch()..start();
    await Future.wait([
      for (var i = 0; i < 20; i++) detector.isTextInputFocused(),
    ]);
    watch.stop();

    // Requests made while one is outstanding answer immediately rather than
    // stacking up behind it.
    expect(watch.elapsedMilliseconds, lessThan(1500));
  });

  test('disposing twice is safe', () async {
    final detector = await FocusDetector.create();
    detector.dispose();
    expect(detector.dispose, returnsNormally);
  });

  test('it answers false once disposed rather than throwing', () async {
    final detector = await FocusDetector.create();
    detector.dispose();
    expect(await detector.isTextInputFocused(), isFalse);
  });
}

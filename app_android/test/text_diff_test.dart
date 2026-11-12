import 'package:flutter_test/flutter_test.dart';
import 'package:mousely/src/text_diff.dart';

void main() {
  test('typing appends', () {
    expect(textDiff('hel', 'hello'), (backspaces: 0, insert: 'lo'));
  });

  test('backspace deletes', () {
    expect(textDiff('hello', 'hel'), (backspaces: 2, insert: ''));
  });

  test('autocorrect replaces the last word', () {
    expect(textDiff('teh', 'the '), (backspaces: 2, insert: 'he '));
  });

  test('an edit in the middle retypes from there', () {
    expect(textDiff('cat sat', 'cut sat'), (backspaces: 6, insert: 'ut sat'));
  });

  test('emoji count as one character each', () {
    expect(textDiff('hi 👋', 'hi 👍'), (backspaces: 1, insert: '👍'));
  });

  test('no change sends nothing', () {
    expect(textDiff('same', 'same'), (backspaces: 0, insert: ''));
  });
}

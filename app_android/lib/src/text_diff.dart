/// What to send so the PC's text goes from [before] to [after].
///
/// The PC only ever sees keystrokes at its caret, which sits at the end of
/// what has been typed. So any edit — autocorrect swapping a word, a
/// suggestion being accepted, a change in the middle — becomes: backspace to
/// the first character that differs, then type the rest again. Simple, and
/// always ends with the PC holding exactly the same text as the phone.
({int backspaces, String insert}) textDiff(String before, String after) {
  final a = before.runes.toList();
  final b = after.runes.toList();
  var common = 0;
  while (common < a.length && common < b.length && a[common] == b[common]) {
    common++;
  }
  return (
    backspaces: a.length - common,
    insert: String.fromCharCodes(b.sublist(common)),
  );
}

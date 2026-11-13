import 'package:flutter_test/flutter_test.dart';
import 'package:mousely_host/src/claude_windows.dart';
import 'package:mousely_host/src/gamepad.dart';
import 'package:mousely_protocol/mousely_protocol.dart' as proto;

void main() {
  group('Claude window detection', () {
    test('Claude Desktop is recognised by its program', () {
      expect(
        classifyClaudeWindow(
          r'C:\Users\me\AppData\Local\Claude\claude.exe',
          'Claude',
        ),
        proto.ClaudeKind.desktop,
      );
    });

    test('Claude Code is recognised in a terminal by its title', () {
      expect(
        classifyClaudeWindow(
          r'C:\Program Files\WindowsApps\WindowsTerminal.exe',
          '✳ Fix the failing tests',
        ),
        proto.ClaudeKind.code,
      );
      expect(
        classifyClaudeWindow(r'C:\Windows\System32\cmd.exe', 'claude'),
        proto.ClaudeKind.code,
      );
    });

    test('other windows are ignored', () {
      expect(
        classifyClaudeWindow(r'C:\x\chrome.exe', 'Claude - Google'),
        isNull,
      );
      expect(
        classifyClaudeWindow(r'C:\x\WindowsTerminal.exe', 'PowerShell'),
        isNull,
      );
      expect(classifyClaudeWindow(r'C:\x\claude.exe', ''), isNull);
    });

    test('scanning the real desktop does not throw', () {
      final finder = ClaudeWindowFinder();
      final windows = finder.find();
      for (final w in windows) {
        expect(w.title, isNotEmpty);
      }
      // A made-up id never resolves to some other window.
      expect(finder.resolve('123456789'), isNull);
    });
  });

  group('gamepad keyboard fallback', () {
    test('a centred pad presses nothing', () {
      final t = KeyboardPadMap.targets(const proto.GamepadState());
      expect(t.keys, isEmpty);
      expect(t.leftMouse, isFalse);
      expect(t.rightMouse, isFalse);
      expect(t.lookX, 0);
      expect(t.lookY, 0);
    });

    test('the left stick walks with WASD', () {
      expect(
        KeyboardPadMap.targets(const proto.GamepadState(leftY: 32767)).keys,
        {0x57},
      );
      expect(
        KeyboardPadMap.targets(
          const proto.GamepadState(leftX: -32767, leftY: -32767),
        ).keys,
        {0x41, 0x53},
      );
      // A small wobble stays still.
      expect(
        KeyboardPadMap.targets(const proto.GamepadState(leftX: 5000)).keys,
        isEmpty,
      );
    });

    test('buttons and triggers map to the usual game keys', () {
      final t = KeyboardPadMap.targets(
        const proto.GamepadState(
          buttons: proto.GamepadState.a | proto.GamepadState.start,
          rightTrigger: 255,
          leftTrigger: 10,
        ),
      );
      expect(t.keys, {0x20, 0x1B});
      expect(t.leftMouse, isTrue, reason: 'right trigger shoots');
      expect(t.rightMouse, isFalse, reason: 'a light left trigger is ignored');
    });

    test('the right stick looks around, finer near the centre', () {
      final full = KeyboardPadMap.targets(
        const proto.GamepadState(rightX: 32767),
      );
      final half = KeyboardPadMap.targets(
        const proto.GamepadState(rightX: 16000),
      );
      expect(full.lookX, closeTo(KeyboardPadMap.lookSpeed, 0.01));
      expect(half.lookX, lessThan(full.lookX / 2));
      final up = KeyboardPadMap.targets(
        const proto.GamepadState(rightY: 32767),
      );
      expect(up.lookY, lessThan(0), reason: 'stick up looks up the screen');
    });
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mousely/src/connection.dart';
import 'package:mousely/src/discovery.dart';
import 'package:mousely/src/storage.dart';
import 'package:mousely/src/ui/connect_screen.dart';
import 'package:mousely/src/ui/control_screen.dart';
import 'package:mousely/src/ui/claude_panel.dart';
import 'package:mousely/src/ui/gamepad_panel.dart';
import 'package:mousely/src/ui/gesture_guide.dart';
import 'package:mousely/src/ui/media_panel.dart';
import 'package:mousely/src/ui/presentation.dart';
import 'package:mousely/src/ui/settings_screen.dart';
import 'package:mousely_ui/mousely_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Every main screen, at every size class and at large text, must lay out
/// without overflowing or throwing.
void main() {
  const sizes = {
    'phone portrait': Size(360, 760),
    'small phone': Size(320, 640),
    'phone landscape': Size(760, 360),
    'tablet': Size(1280, 800),
  };
  const scales = [1.0, 1.5];

  late Storage storage;
  late MouselyLink link;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = await Storage.load(secrets: MemorySecretStore());
    storage.settings.guideSeen = true;
    link = MouselyLink(storage: storage, deviceName: 'Test phone');
  });

  Future<void> pump(
    WidgetTester tester,
    Widget screen,
    Size size,
    double scale,
  ) async {
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildMouselyTheme(),
        home: MediaQuery.withClampedTextScaling(
          minScaleFactor: scale,
          maxScaleFactor: scale,
          child: screen,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
  }

  for (final entry in sizes.entries) {
    for (final scale in scales) {
      final where = '${entry.key} at ${scale}x text';

      testWidgets('connect screen fits — $where', (tester) async {
        await pump(
          tester,
          ConnectScreen(
            link: link,
            discovery: DiscoveryService(),
            storage: storage,
          ),
          entry.value,
          scale,
        );
        expect(find.text('SCAN THE CODE ON YOUR PC'), findsOneWidget);
        await _settle(tester);
      });

      testWidgets('control screen fits — $where', (tester) async {
        await pump(
          tester,
          ControlScreen(link: link, storage: storage),
          entry.value,
          scale,
        );
        // Not connected in this test, so the reconnect overlay is up.
        expect(find.text('CHOOSE ANOTHER PC'), findsOneWidget);
        await _settle(tester);
      });

      testWidgets('settings fit — $where', (tester) async {
        await pump(
          tester,
          SettingsScreen(link: link, storage: storage, onChanged: () {}),
          entry.value,
          scale,
        );
        await _settle(tester);
      });

      testWidgets('gesture guide fits — $where', (tester) async {
        await pump(tester, const GestureGuideScreen(), entry.value, scale);
        await _settle(tester);
      });
    }
  }

  final panels = <String, Widget Function()>{
    'presenter': () => PresentationPanel(
      link: link,
      settings: storage.settings,
      onSettingsChanged: storage.saveSettings,
    ),
    'gamepad': () => GamepadPanel(link: link),
    'media remote': () => MediaPanel(link: link),
    'Claude remote': () => ClaudePanel(link: link),
  };
  for (final panel in panels.entries) {
    for (final entry in sizes.entries) {
      for (final scale in scales) {
        testWidgets(
          'the ${panel.key} lays out — ${entry.key} at ${scale}x text',
          (tester) async {
            await pump(
              tester,
              Scaffold(body: SafeArea(child: panel.value())),
              entry.value,
              scale,
            );
            await _settle(tester);
          },
        );
      }
    }
  }

  testWidgets('changing a setting reaches the saved settings', (tester) async {
    var changes = 0;
    await pump(
      tester,
      SettingsScreen(link: link, storage: storage, onChanged: () => changes++),
      const Size(360, 760),
      1,
    );
    await tester.tap(find.text('Momentum'));
    await tester.pump();
    expect(storage.settings.momentum, isFalse);
    expect(changes, 1);
  });
}

/// Fails on any exception the screen raised, then unmounts it so animations
/// that run forever (spinners, the search radar) stop with it.
Future<void> _settle(WidgetTester tester) async {
  expect(tester.takeException(), isNull);
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 1));
}

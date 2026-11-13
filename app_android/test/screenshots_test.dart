// Renders every main screen to PNG with real fonts, for checking the design
// by eye. Skipped unless MOUSELY_SHOTS names an output folder:
//
//   set MOUSELY_SHOTS=C:\some\folder && flutter test test/screenshots_test.dart
@TestOn('windows')
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mousely/src/connection.dart';
import 'package:mousely/src/discovery.dart';
import 'package:mousely/src/storage.dart';
import 'package:mousely/src/ui/claude_panel.dart';
import 'package:mousely/src/ui/connect_screen.dart';
import 'package:mousely/src/ui/control_screen.dart';
import 'package:mousely/src/ui/gamepad_panel.dart';
import 'package:mousely/src/ui/media_panel.dart';
import 'package:mousely/src/ui/presentation.dart';
import 'package:mousely/src/ui/settings_screen.dart';
import 'package:mousely_protocol/mousely_protocol.dart' as proto;
import 'package:mousely_ui/mousely_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A link that claims to be connected, so screens render as in use.
class _ShowLink extends MouselyLink {
  _ShowLink({required super.storage}) : super(deviceName: 'Phone') {
    currentHost = const SavedHost(
      hostId: 'h',
      hostName: 'Desktop-KH',
      fingerprint: '',
      addresses: ['192.168.1.71'],
      port: 47655,
    );
    latencyMs.value = 4;
    claudeWindows.value = const [
      proto.ClaudeWindowInfo(
        id: '1',
        kind: proto.ClaudeKind.code,
        title: '✳ Waiting for approval: npm test',
        active: true,
      ),
      proto.ClaudeWindowInfo(
        id: '2',
        kind: proto.ClaudeKind.desktop,
        title: 'Claude',
      ),
    ];
    hostState = const proto.HostState(
      volume: 0.62,
      muted: false,
      dndEnabled: true,
      pointerVisible: false,
    );
  }

  @override
  bool get connected => true;

  @override
  LinkState get state => LinkState.connected;
}

Future<void> _loadFont(String family, List<String> paths) async {
  final loader = FontLoader(family);
  var any = false;
  for (final path in paths) {
    final file = File(path);
    if (!file.existsSync()) continue;
    loader.addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
    any = true;
  }
  if (any) await loader.load();
}

void main() {
  final out = Platform.environment['MOUSELY_SHOTS'];

  late Storage storage;
  late _ShowLink link;

  setUpAll(() async {
    if (out == null) return;
    final fonts = '${Platform.environment['WINDIR'] ?? r'C:\Windows'}\\Fonts';
    // flutter_tester.exe lives in <flutter>/bin/cache/artifacts/engine/<os>.
    var root = File(Platform.resolvedExecutable).parent;
    for (var i = 0; i < 5; i++) {
      root = root.parent;
    }
    final flutterRoot = root.path;
    await _loadFont('Segoe', [
      '$fonts\\segoeui.ttf',
      '$fonts\\segoeuib.ttf',
      '$fonts\\seguisb.ttf',
    ]);
    await _loadFont('monospace', [
      '$fonts\\consola.ttf',
      '$fonts\\consolab.ttf',
    ]);
    await _loadFont('MaterialIcons', [
      '$flutterRoot\\bin\\cache\\artifacts\\material_fonts\\MaterialIcons-Regular.otf',
    ]);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = await Storage.load(secrets: MemorySecretStore());
    storage.settings.guideSeen = true;
    link = _ShowLink(storage: storage);
  });

  Future<void> shoot(
    WidgetTester tester,
    String name,
    Widget screen, {
    Size size = const Size(390, 844),
    Future<void> Function()? before,
  }) async {
    tester.view.physicalSize = size * 3;
    tester.view.devicePixelRatio = 3;
    tester.view.padding = const FakeViewPadding(top: 72, bottom: 48);
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildMouselyTheme().copyWith(
            textTheme: buildMouselyTheme().textTheme.apply(fontFamily: 'Segoe'),
          ),
          home: screen,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    if (before != null) await before();
    await tester.runAsync(() async {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File(
        '$out${Platform.pathSeparator}$name.png',
      ).writeAsBytesSync(bytes!.buffer.asUint8List());
    });
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  final skip = out == null ? 'set MOUSELY_SHOTS to render screenshots' : null;

  testWidgets(
    'trackpad',
    (t) => shoot(t, '1-trackpad', ControlScreen(link: link, storage: storage)),
    skip: skip != null,
  );

  testWidgets(
    'presenter',
    (t) => shoot(
      t,
      '2-present',
      Scaffold(
        body: SafeArea(
          child: PresentationPanel(
            link: link,
            settings: storage.settings,
            onSettingsChanged: storage.saveSettings,
          ),
        ),
      ),
    ),
    skip: skip != null,
  );

  testWidgets(
    'gamepad',
    (t) => shoot(
      t,
      '3-gamepad',
      Scaffold(
        body: SafeArea(child: GamepadPanel(link: link)),
      ),
      size: const Size(844, 390),
    ),
    skip: skip != null,
  );

  testWidgets(
    'media',
    (t) => shoot(
      t,
      '4-media',
      Scaffold(
        body: SafeArea(child: MediaPanel(link: link)),
      ),
    ),
    skip: skip != null,
  );

  testWidgets(
    'claude',
    (t) => shoot(
      t,
      '5-claude',
      Scaffold(
        body: SafeArea(child: ClaudePanel(link: link)),
      ),
    ),
    skip: skip != null,
  );

  testWidgets(
    'settings',
    (t) => shoot(
      t,
      '6-settings',
      SettingsScreen(link: link, storage: storage, onChanged: () {}),
    ),
    skip: skip != null,
  );

  testWidgets('connect', (t) async {
    await link.disconnect();
    await shoot(
      t,
      '7-connect',
      ConnectScreen(
        link: MouselyLink(storage: storage, deviceName: 'Phone'),
        discovery: DiscoveryService(),
        storage: storage,
      ),
    );
  }, skip: skip != null);
}

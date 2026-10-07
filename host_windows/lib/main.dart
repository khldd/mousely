import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';
import 'package:mousely_protocol/mousely_protocol.dart' as proto;

import 'src/input_engine.dart';
import 'src/notification_controller.dart';
import 'src/pairing_store.dart';
import 'src/server.dart';
import 'src/ui/host_home.dart';
import 'src/ui/pointer_overlay.dart';
import 'src/ui/theme.dart';
import 'src/volume_controller.dart';
import 'src/window_control.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final store = await PairingStore.load();
  final settings = store.settings;

  final input = InputEngine(
    sensitivity: settings.sensitivity,
    acceleration: settings.acceleration,
    scrollSpeed: settings.scrollSpeed,
    naturalScrolling: settings.naturalScrolling,
  );

  final notifications = NotificationController();

  final server = MouselyServer(
    store: store,
    input: input,
    notifications: notifications,
    // Null when Core Audio will not bind, in which case the server falls back
    // to media keys for volume.
    volume: VolumeController.tryCreate(),
  );

  await server.start();

  runApp(MouselyHostApp(
    server: server,
    input: input,
    notifications: notifications,
  ));
}

class MouselyHostApp extends StatelessWidget {
  const MouselyHostApp({
    required this.server,
    required this.input,
    required this.notifications,
    super.key,
  });

  final MouselyServer server;
  final InputEngine input;
  final NotificationController notifications;

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Mousely Host',
        debugShowCheckedModeBanner: false,
        theme: MouselyTheme.dark,
        home: HostShell(
          server: server,
          input: input,
          notifications: notifications,
        ),
      );
}

/// Switches the single application window between two jobs: the control panel
/// you pair from, and a full-desktop click-through overlay that draws the
/// digital pointer.
///
/// Flutter on Windows gives an app one window, so it changes costume rather
/// than opening a second one. While the overlay is up the panel is not
/// reachable — which is fine, because at that point the phone is the interface.
class HostShell extends StatefulWidget {
  const HostShell({
    required this.server,
    required this.input,
    required this.notifications,
    super.key,
  });

  final MouselyServer server;
  final InputEngine input;
  final NotificationController notifications;

  @override
  State<HostShell> createState() => _HostShellState();
}

class _HostShellState extends State<HostShell> with WidgetsBindingObserver {
  bool _pointerVisible = false;
  proto.PointerStyle _pointerStyle = proto.PointerStyle.dot;
  double _pointerSize = 0.5;

  WindowControl? _window;
  ({int left, int top, int width, int height})? _panelBounds;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.server.onPointerChanged = _onPointerChanged;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.server.onPointerChanged = null;
    // Never leave the user's notifications switched off because the host
    // happened to close while quiet mode was on.
    widget.notifications.restore();
    super.dispose();
  }

  @override
  Future<AppExitResponse> didRequestAppExit() async {
    widget.notifications.restore();
    widget.input.releaseAll();
    return AppExitResponse.exit;
  }

  /// Resolved lazily: the native window does not exist yet when [initState]
  /// runs on the first frame.
  WindowControl? get _windowControl => _window ??= WindowControl.find();

  void _onPointerChanged(
    bool visible,
    proto.PointerStyle style,
    double size,
  ) {
    setState(() {
      _pointerStyle = style;
      _pointerSize = size;
    });

    if (visible == _pointerVisible) {
      // Style or size changed while already visible — reapply the layer alpha,
      // since spotlight needs a translucent window and the others do not.
      if (visible) _applyLayerFor(style);
      return;
    }

    setState(() => _pointerVisible = visible);
    visible ? _enterOverlayMode(style) : _leaveOverlayMode();
  }

  void _enterOverlayMode(proto.PointerStyle style) {
    final window = _windowControl;
    if (window == null) return;

    _panelBounds = window.bounds;

    final screen = widget.input.virtualScreen;
    window
      ..setFrameless(true)
      ..setSkipTaskbar(true)
      ..setClickThrough(true)
      ..setBounds(
        left: screen.left,
        top: screen.top,
        width: screen.width,
        height: screen.height,
        topMost: true,
      )
      ..showInactive();

    _applyLayerFor(style);
  }

  /// The spotlight dims the whole desktop, so it needs the window itself to be
  /// translucent. The dot and ring want a crisp mark over a fully invisible
  /// background.
  void _applyLayerFor(proto.PointerStyle style) => _windowControl
      ?.enableTransparency(
        alpha: style == proto.PointerStyle.spotlight ? 165 : 255,
      );

  void _leaveOverlayMode() {
    final window = _windowControl;
    if (window == null) return;

    window
      ..disableTransparency()
      ..setClickThrough(false)
      ..setSkipTaskbar(false)
      ..setFrameless(false)
      ..setTopMost(false);

    final bounds = _panelBounds;
    if (bounds != null) {
      window.setBounds(
        left: bounds.left,
        top: bounds.top,
        width: bounds.width,
        height: bounds.height,
      );
    }
    window.show();
  }

  @override
  Widget build(BuildContext context) {
    if (_pointerVisible) {
      return Scaffold(
        // Exactly the colour key the layered window treats as transparent, so
        // everything except the pointer itself disappears.
        backgroundColor: const Color(0xFF000000),
        body: PointerOverlay(
          engine: widget.input,
          style: _pointerStyle,
          size: _pointerSize,
        ),
      );
    }
    return HostHome(server: widget.server, input: widget.input);
  }
}

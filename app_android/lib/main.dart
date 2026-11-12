import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'src/connection.dart';
import 'src/discovery.dart';
import 'src/storage.dart';
import 'src/ui/connect_screen.dart';
import 'src/ui/control_screen.dart';
import 'package:mousely_ui/mousely_ui.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Every orientation: the trackpad and presenter adapt to landscape and to
  // tablets. Drawn edge to edge, behind transparent system bars.
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarDividerColor: Colors.transparent,
    systemNavigationBarIconBrightness: Brightness.light,
    systemNavigationBarContrastEnforced: false,
  ));

  final storage = await Storage.load();
  final link = MouselyLink(
    storage: storage,
    deviceName: await _deviceName(),
  );
  final discovery = DiscoveryService();

  if (storage.settings.keepScreenOn) {
    await WakelockPlus.enable();
  }

  runApp(MouselyApp(
    link: link,
    discovery: discovery,
    storage: storage,
  ));
}

/// A recognisable name for this phone, shown on the PC when pairing.
Future<String> _deviceName() async {
  try {
    final info = await DeviceInfoPlugin().androidInfo;
    final manufacturer = info.manufacturer.trim();
    final model = info.model.trim();

    // Many devices already include the maker in the model ("Pixel 8" on a
    // Google device), so avoid "Google Google Pixel 8".
    if (model.toLowerCase().startsWith(manufacturer.toLowerCase())) {
      return model;
    }
    return '${_capitalise(manufacturer)} $model'.trim();
  } on Object {
    return 'Android phone';
  }
}

String _capitalise(String value) =>
    value.isEmpty ? value : value[0].toUpperCase() + value.substring(1);

class MouselyApp extends StatefulWidget {
  const MouselyApp({
    required this.link,
    required this.discovery,
    required this.storage,
    super.key,
  });

  final MouselyLink link;
  final DiscoveryService discovery;
  final Storage storage;

  @override
  State<MouselyApp> createState() => _MouselyAppState();
}

class _MouselyAppState extends State<MouselyApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.link.addListener(_onLinkChanged);
    widget.discovery.onBeacon = widget.link.onBeacon;
    _begin();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.link.removeListener(_onLinkChanged);
    super.dispose();
  }

  Future<void> _begin() async {
    await widget.discovery.start();

    // Returning users land straight on the trackpad rather than a picker.
    final last = widget.storage.lastHost;
    if (last != null) await widget.link.connectTo(last);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        widget.discovery.start();
        // The network may have changed while the screen was off.
        widget.link.onResume();
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
      case AppLifecycleState.hidden:
        // Stop listening for beacons in the background; the control socket is
        // left alone so a brief screen-off does not drop the connection.
        widget.discovery.stop();
      case AppLifecycleState.inactive:
        break;
    }
  }

  /// Only the choice of screen depends on the link here; rebuilding the
  /// whole app for every state push would be wasted work.
  bool? _lastShowControls;

  void _onLinkChanged() {
    if (!mounted) return;
    final show = _showControls;
    if (show == _lastShowControls) return;
    _lastShowControls = show;
    setState(() {});
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Mousely',
        debugShowCheckedModeBanner: false,
        theme: buildMouselyTheme(),
        // Stay on the controls through a dropped connection rather than
        // throwing the user back to the picker. Reconnection is automatic, and
        // the control screen shows the reconnecting state in its header —
        // being bounced out of the trackpad mid-talk would be far worse.
        home: _showControls
            ? ControlScreen(link: widget.link, storage: widget.storage)
            : ConnectScreen(
                link: widget.link,
                discovery: widget.discovery,
                storage: widget.storage,
              ),
      );

  bool get _showControls =>
      widget.link.currentHost != null &&
      switch (widget.link.state) {
        LinkState.connected ||
        LinkState.connecting ||
        LinkState.reconnecting =>
          true,
        // A failure needs a decision (pair again, retry), which the connect
        // screen offers.
        LinkState.idle || LinkState.failed => false,
      };
}

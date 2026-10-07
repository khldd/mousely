import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:mousely_protocol/mousely_protocol.dart' as proto;

import 'focus_detector.dart';
import 'input_engine.dart';
import 'notification_controller.dart';
import 'pairing_store.dart';
import 'volume_controller.dart';

const String hostVersion = '1.0.0';

/// A phone currently connected to this host.
class ConnectedClient {
  ConnectedClient({
    required this.socket,
    required this.remoteAddress,
  });

  final WebSocket socket;
  final String remoteAddress;

  String deviceName = 'Phone';
  String platform = 'unknown';

  /// Set once the connection is authenticated, either by token or by PIN.
  PairedDevice? device;

  bool get authenticated => device != null;

  /// Live pairing challenge, present only while this client is entering a PIN.
  PendingPairing? pairing;

  /// The last focus answer this phone was told about, so it only hears about
  /// changes. Null until the first click, which always reports.
  bool? lastKeyboardHint;

  void send(proto.HostMessage message) {
    try {
      socket.add(proto.Codec.encodeHost(message));
    } on Object {
      // The socket is closing; the done handler will clean this client up.
    }
  }
}

/// A PIN challenge shown on the PC and awaiting entry on the phone.
class PendingPairing {
  PendingPairing({required this.pin, required this.deviceName})
      : expiresAt = DateTime.now().add(const Duration(minutes: 3));

  final String pin;
  final String deviceName;
  final DateTime expiresAt;

  int attemptsLeft = 5;

  bool get expired => DateTime.now().isAfter(expiresAt);
}

/// The Mousely host: a discovery beacon, a WebSocket control channel, and the
/// dispatch layer that turns phone commands into real input on this PC.
class MouselyServer extends ChangeNotifier {
  MouselyServer({
    required this.store,
    required this.input,
    required this.notifications,
    this.volume,
  });

  final PairingStore store;
  final InputEngine input;
  final NotificationController notifications;
  final VolumeController? volume;

  HttpServer? _http;
  RawDatagramSocket? _beaconSocket;
  Timer? _beaconTimer;

  FocusDetector? _focus;
  Timer? _focusCheckTimer;

  /// Focus does not land the instant the click is injected, so the check waits
  /// for the application to finish reacting. Long enough for a browser to move
  /// focus into an input, short enough to feel immediate.
  static const _focusSettleDelay = Duration(milliseconds: 180);

  final List<ConnectedClient> _clients = [];
  List<ConnectedClient> get clients => List.unmodifiable(_clients);

  /// Clients currently waiting for the user to type a PIN. The host UI shows
  /// these so the user knows what to enter on the phone.
  List<ConnectedClient> get pendingPairings =>
      _clients.where((c) => c.pairing != null && !c.pairing!.expired).toList();

  String? _lastError;
  String? get lastError => _lastError;

  bool _disposed = false;

  /// [stop] runs during disposal and notifies as it tears connections down,
  /// which a plain [notifyListeners] would reject. Everything here notifies
  /// through this instead so shutdown stays quiet.
  void _notify() {
    if (_disposed) return;
    notifyListeners();
  }

  bool get running => _http != null;

  int get port => store.settings.port;

  /// IPv4 addresses this PC can be reached on, for the "connect manually"
  /// hint in the UI.
  List<String> localAddresses = [];

  /// Called when the digital pointer is toggled, so the overlay can react.
  void Function(bool visible, proto.PointerStyle style, double size)?
      onPointerChanged;

  static final _random = Random.secure();

  // -------------------------------------------------------------------------
  // Lifecycle
  // -------------------------------------------------------------------------

  Future<void> start() async {
    await stop();
    _lastError = null;

    try {
      _http = await HttpServer.bind(InternetAddress.anyIPv4, port, shared: true);
    } on SocketException catch (e) {
      _lastError = 'Could not listen on port $port: ${e.osError?.message ?? e.message}';
      _notify();
      return;
    }

    _http!.listen(_handleRequest, onError: (Object _) {});

    // Spawning the UI Automation worker can fail on a locked-down machine;
    // that only costs the automatic keyboard, so it must not stop the server.
    try {
      _focus ??= await FocusDetector.create();
    } on Object {
      _focus = null;
    }

    await _refreshAddresses();
    await _startBeacon();

    _notify();
  }

  Future<void> stop() async {
    _beaconTimer?.cancel();
    _beaconTimer = null;
    _focusCheckTimer?.cancel();
    _focusCheckTimer = null;
    _beaconSocket?.close();
    _beaconSocket = null;

    for (final client in _clients.toList()) {
      await client.socket.close();
    }
    _clients.clear();

    await _http?.close(force: true);
    _http = null;

    input.releaseAll();
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stop());
    _focus?.dispose();
    _focus = null;
    super.dispose();
  }

  // -------------------------------------------------------------------------
  // Discovery
  // -------------------------------------------------------------------------

  Future<void> _refreshAddresses() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      localAddresses = [
        for (final i in interfaces)
          for (final a in i.addresses) a.address,
      ];
    } on Object {
      localAddresses = [];
    }
  }

  Future<void> _startBeacon() async {
    try {
      _beaconSocket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      _beaconSocket!.broadcastEnabled = true;
    } on Object catch (e) {
      _lastError = 'Discovery unavailable: $e';
      return;
    }

    void broadcast() {
      final socket = _beaconSocket;
      if (socket == null) return;

      // One beacon per local address, so a PC on both Wi-Fi and Ethernet
      // advertises the address the phone can actually reach it on.
      for (final address in localAddresses) {
        final beacon = proto.HostBeacon(
          hostName: Platform.localHostname,
          hostId: store.hostId,
          address: address,
          port: port,
          version: hostVersion,
          requiresPairing: store.devices.isEmpty,
        );
        try {
          socket.send(
            utf8.encode(beacon.encode()),
            InternetAddress('255.255.255.255'),
            proto.discoveryPort,
          );
        } on Object {
          // A single interface refusing broadcast should not stop the others.
        }
      }
    }

    broadcast();
    _beaconTimer = Timer.periodic(proto.discoveryInterval, (_) => broadcast());
  }

  // -------------------------------------------------------------------------
  // Connections
  // -------------------------------------------------------------------------

  Future<void> _handleRequest(HttpRequest request) async {
    if (request.uri.path != '/ws') {
      request.response
        ..statusCode = HttpStatus.notFound
        ..write('Mousely Host $hostVersion');
      await request.response.close();
      return;
    }

    if (!WebSocketTransformer.isUpgradeRequest(request)) {
      request.response
        ..statusCode = HttpStatus.badRequest
        ..write('Expected a WebSocket upgrade');
      await request.response.close();
      return;
    }

    final WebSocket socket;
    try {
      socket = await WebSocketTransformer.upgrade(request);
    } on Object {
      return;
    }

    final client = ConnectedClient(
      socket: socket,
      remoteAddress: request.connectionInfo?.remoteAddress.address ?? '?',
    );
    _clients.add(client);
    _notify();

    socket.listen(
      (dynamic data) => _handleFrame(client, data),
      onError: (Object _) => _dropClient(client),
      onDone: () => _dropClient(client),
      cancelOnError: true,
    );
  }

  void _dropClient(ConnectedClient client) {
    if (!_clients.remove(client)) return;
    // A phone that vanishes mid-drag must not leave the button held down.
    if (input.heldButtons.isNotEmpty) input.releaseAll();
    _notify();
  }

  void _handleFrame(ConnectedClient client, dynamic data) {
    if (data is! String) return;

    final proto.ClientMessage message;
    try {
      message = proto.Codec.decodeClient(data);
    } on proto.ProtocolError catch (e) {
      client.send(proto.HostError(e.message));
      return;
    }

    // Only hello and pair are accepted before authentication; everything else
    // is refused so an unpaired phone on the network cannot drive the PC.
    if (!client.authenticated &&
        message is! proto.Hello &&
        message is! proto.PairRequest) {
      client.send(const proto.HostError('not paired'));
      return;
    }

    switch (message) {
      case proto.Hello():
        _handleHello(client, message);
      case proto.PairRequest():
        _handlePairRequest(client, message);
      case proto.MouseMove():
        input.moveRelative(message.dx, message.dy);
      case proto.MouseButtonEvent():
        input.setButton(message.button, pressed: message.pressed);
        // The end of a drag can also land in a text field.
        if (message.button == proto.MouseButton.left && !message.pressed) {
          _scheduleFocusCheck(client);
        }
      case proto.MouseClick():
        input.click(message.button, count: message.count);
        if (message.button == proto.MouseButton.left) {
          _scheduleFocusCheck(client);
        }
      case proto.ScrollCommand():
        input.scroll(message.dx, message.dy);
      case proto.SlideCommand():
        input.slide(message.action);
      case proto.VolumeCommand():
        _handleVolume(message);
      case proto.MediaCommand():
        input.media(message.action);
      case proto.PointerCommand():
        // Record the new state before broadcasting, otherwise the state pushed
        // to the phone still describes the previous frame.
        _pointerVisible = message.visible;
        onPointerChanged?.call(message.visible, message.style, message.size);
        _broadcastState();
      case proto.DndCommand():
        notifications.setSilenced(message.enabled);
        _broadcastState();
      case proto.TypeText():
        input.typeText(message.text);
      case proto.KeyPress():
        input.special(message.key);
      case proto.Ping():
        client.send(proto.Pong(message.seq));
    }
  }

  void _handleHello(ConnectedClient client, proto.Hello hello) {
    client.deviceName = hello.deviceName;
    client.platform = hello.platform;

    if (hello.version != proto.protocolVersion) {
      client.send(proto.HostError(
        'This phone speaks protocol v${hello.version}, '
        'but the host speaks v${proto.protocolVersion}. Update both apps.',
      ));
      client.socket.close();
      return;
    }

    final token = hello.token;
    if (token != null && token.isNotEmpty) {
      final device = store.deviceForToken(token);
      if (device != null) {
        client.device = device;
        client.pairing = null;
        unawaited(store.touch(device));
        client.send(proto.Welcome(
          token: token,
          hostName: Platform.localHostname,
          hostVersion: hostVersion,
        ));
        _sendState(client);
        _notify();
        return;
      }
    }

    // Unknown or missing token: challenge with a PIN shown on the PC.
    client.pairing = PendingPairing(
      pin: _newPin(),
      deviceName: hello.deviceName,
    );
    client.send(const proto.PairRequired());
    _notify();
  }

  void _handlePairRequest(ConnectedClient client, proto.PairRequest request) {
    final pairing = client.pairing;
    if (pairing == null) {
      client.send(const proto.PairFailed(proto.PairFailure.rejected));
      return;
    }
    if (pairing.expired) {
      client.pairing = null;
      client.send(const proto.PairFailed(proto.PairFailure.expired));
      _notify();
      return;
    }
    if (pairing.attemptsLeft <= 0) {
      client.send(const proto.PairFailed(proto.PairFailure.tooManyAttempts));
      return;
    }

    if (request.pin != pairing.pin) {
      pairing.attemptsLeft--;
      client.send(proto.PairFailed(
        proto.PairFailure.wrongPin,
        attemptsLeft: pairing.attemptsLeft,
      ));
      if (pairing.attemptsLeft <= 0) {
        client.pairing = null;
        client.socket.close();
      }
      _notify();
      return;
    }

    unawaited(() async {
      final token = await store.pairDevice(
        id: _newId(),
        name: request.deviceName,
        platform: request.platform,
      );
      client.device = store.deviceForToken(token);
      client.pairing = null;
      client.send(proto.Welcome(
        token: token,
        hostName: Platform.localHostname,
        hostVersion: hostVersion,
      ));
      _sendState(client);
      _notify();
    }());
  }

  /// Reports back, shortly after a click, whether focus landed somewhere the
  /// user can type — letting the phone raise its keyboard by itself.
  ///
  /// Only the most recent click matters, so a burst of rapid clicking results
  /// in one answer rather than a queue of stale ones.
  void _scheduleFocusCheck(ConnectedClient client) {
    _focusCheckTimer?.cancel();
    _focusCheckTimer = Timer(_focusSettleDelay, () async {
      final detector = _focus;
      if (detector == null) return;

      // Awaited, never blocking: the expensive half of this lives in another
      // isolate precisely so a window that will not answer cannot stall
      // cursor movement queued up behind it.
      final focused = await detector.isTextInputFocused();

      // The phone may well have gone away while we were waiting.
      if (!_clients.contains(client) || !client.authenticated) return;

      // Only changes are worth sending. Repeating "still a text field" after
      // every click inside the same field is what makes a keyboard the user
      // deliberately swiped away climb straight back up.
      if (client.lastKeyboardHint == focused) return;
      client.lastKeyboardHint = focused;

      client.send(proto.KeyboardHint(textFieldFocused: focused));
    });
  }

  void _handleVolume(proto.VolumeCommand command) {
    final controller = volume;

    // Prefer the audio endpoint for exact levels, but fall back to media keys
    // on machines where Core Audio would not bind.
    if (controller == null) {
      input.volumeStep(command.action);
      _broadcastState();
      return;
    }

    switch (command.action) {
      case proto.VolumeAction.up:
        controller.nudge(0.02);
      case proto.VolumeAction.down:
        controller.nudge(-0.02);
      case proto.VolumeAction.toggleMute:
        controller.setMuted(!(controller.muted ?? false));
      case proto.VolumeAction.set:
        final level = command.level;
        if (level != null) controller.setLevel(level);
    }
    _broadcastState();
  }

  // -------------------------------------------------------------------------
  // State sync
  // -------------------------------------------------------------------------

  proto.HostState get currentState => proto.HostState(
        volume: volume?.level ?? 0,
        muted: volume?.muted ?? false,
        dndEnabled: notifications.silenced,
        pointerVisible: _pointerVisible,
      );

  bool _pointerVisible = false;
  set pointerVisible(bool value) {
    _pointerVisible = value;
    _broadcastState();
  }

  void _sendState(ConnectedClient client) => client.send(currentState);

  void _broadcastState() {
    final state = currentState;
    for (final client in _clients) {
      if (client.authenticated) client.send(state);
    }
    _notify();
  }

  /// Disconnects a phone and forgets its token.
  Future<void> revoke(PairedDevice device) async {
    for (final client in _clients.toList()) {
      if (client.device?.id == device.id) {
        await client.socket.close();
        _clients.remove(client);
      }
    }
    await store.forget(device.id);
    _notify();
  }

  static String _newPin() =>
      List.generate(6, (_) => _random.nextInt(10)).join();

  static String _newId() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    return base64Url.encode(bytes);
  }
}

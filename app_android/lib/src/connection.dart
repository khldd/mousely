import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:mousely_protocol/mousely_protocol.dart' as proto;

import 'storage.dart';

enum LinkState {
  /// Nothing connected, nothing being attempted.
  idle,
  connecting,

  /// Connected, but the host is showing a PIN we need to answer.
  awaitingPin,
  connected,
  failed,
}

/// The phone's side of the control channel.
///
/// Owns the socket, the pairing handshake, reconnection, and the outbound
/// coalescing that keeps a 120 Hz finger from turning into 120 packets a
/// second of tiny writes.
class MouselyLink extends ChangeNotifier {
  MouselyLink({required this.storage, required this.deviceName});

  final Storage storage;
  final String deviceName;

  WebSocket? _socket;
  StreamSubscription<dynamic>? _subscription;

  LinkState _state = LinkState.idle;
  LinkState get state => _state;

  /// Human-readable detail for the current state — an error, or which PC we
  /// are talking to.
  String? message;

  SavedHost? currentHost;
  String? _pendingHostId;
  String? _pendingHostName;
  String? _pendingAddress;
  int _pendingPort = proto.defaultControlPort;

  proto.HostState hostState = const proto.HostState(
    volume: 0,
    muted: false,
    dndEnabled: false,
    pointerVisible: false,
  );

  int? latencyMs;
  int _pingSeq = 0;
  DateTime? _pingSentAt;
  Timer? _pingTimer;

  /// Pairing feedback for the PIN screen.
  int? attemptsLeft;
  bool pinRejected = false;

  /// Raised when the PC reports that a click landed on (or left) a text field,
  /// so the UI can bring its keyboard up without a second tap.
  void Function(bool textFieldFocused)? onKeyboardHint;

  bool _intentionalDisconnect = false;
  Timer? _reconnectTimer;
  int _reconnectAttempts = 0;

  bool get connected => _state == LinkState.connected;

  // -------------------------------------------------------------------------
  // Connecting
  // -------------------------------------------------------------------------

  Future<void> connectToBeacon(proto.HostBeacon beacon) {
    final saved = storage.hostById(beacon.hostId);
    return _connect(
      address: beacon.address,
      port: beacon.port,
      hostId: beacon.hostId,
      hostName: beacon.hostName,
      token: saved?.token,
    );
  }

  Future<void> connectToSaved(SavedHost host) => _connect(
        address: host.lastAddress,
        port: host.port,
        hostId: host.hostId,
        hostName: host.hostName,
        token: host.token,
      );

  /// Connects to a manually typed address, where we know nothing in advance.
  Future<void> connectManual(String address, int port) => _connect(
        address: address,
        port: port,
        hostId: null,
        hostName: address,
        token: null,
      );

  Future<void> _connect({
    required String address,
    required int port,
    required String? hostId,
    required String? hostName,
    required String? token,
  }) async {
    await _teardown();

    _intentionalDisconnect = false;
    _pendingHostId = hostId;
    _pendingHostName = hostName;
    _pendingAddress = address;
    _pendingPort = port;

    _setState(LinkState.connecting, 'Connecting to ${hostName ?? address}…');

    final uri = Uri(scheme: 'ws', host: address, port: port, path: '/ws');

    try {
      final socket = await WebSocket.connect(uri.toString())
          .timeout(const Duration(seconds: 6));
      _socket = socket;

      _subscription = socket.listen(
        _onFrame,
        onError: (Object _) => _onDropped(),
        onDone: _onDropped,
        cancelOnError: true,
      );

      _send(proto.Hello(
        deviceName: deviceName,
        platform: 'android',
        token: token,
      ));
    } on TimeoutException {
      _setState(LinkState.failed, 'That PC did not answer in time.');
      _scheduleReconnect();
    } on SocketException catch (e) {
      _setState(LinkState.failed, _friendlySocketError(e));
      _scheduleReconnect();
    } on Object catch (e) {
      _setState(LinkState.failed, 'Could not connect: $e');
      _scheduleReconnect();
    }
  }

  String _friendlySocketError(SocketException e) {
    final reason = e.osError?.message ?? e.message;
    if (reason.contains('refused')) {
      return 'That PC refused the connection. Is Mousely Host running?';
    }
    if (reason.contains('unreachable') || reason.contains('route')) {
      return 'Cannot reach that PC. Are you both on the same Wi-Fi?';
    }
    return reason;
  }

  // -------------------------------------------------------------------------
  // Incoming frames
  // -------------------------------------------------------------------------

  void _onFrame(dynamic data) {
    if (data is! String) return;

    final proto.HostMessage message;
    try {
      message = proto.Codec.decodeHost(data);
    } on proto.ProtocolError {
      return;
    }

    switch (message) {
      case proto.Welcome():
        _onWelcome(message);
      case proto.PairRequired():
        pinRejected = false;
        attemptsLeft = null;
        _setState(LinkState.awaitingPin,
            'Enter the PIN shown on ${_pendingHostName ?? 'your PC'}');
      case proto.PairFailed():
        pinRejected = true;
        attemptsLeft = message.attemptsLeft;
        _setState(LinkState.awaitingPin, switch (message.reason) {
          proto.PairFailure.wrongPin => 'Wrong PIN, try again',
          proto.PairFailure.expired => 'That PIN expired — reconnect to get a new one',
          proto.PairFailure.tooManyAttempts => 'Too many attempts',
          proto.PairFailure.rejected => 'The PC refused pairing',
        });
      case proto.HostState():
        hostState = message;
        notifyListeners();
      case proto.KeyboardHint():
        onKeyboardHint?.call(message.textFieldFocused);
      case proto.Pong():
        if (message.seq == _pingSeq && _pingSentAt != null) {
          latencyMs = DateTime.now().difference(_pingSentAt!).inMilliseconds;
          notifyListeners();
        }
      case proto.HostError():
        this.message = message.message;
        notifyListeners();
    }
  }

  void _onWelcome(proto.Welcome welcome) {
    _reconnectAttempts = 0;
    pinRejected = false;

    final host = SavedHost(
      // A manually entered host has no id until the PC tells us who it is.
      hostId: _pendingHostId ?? welcome.hostName,
      hostName: welcome.hostName,
      token: welcome.token,
      lastAddress: _pendingAddress ?? '',
      port: _pendingPort,
    );
    currentHost = host;
    unawaited(storage.saveHost(host));

    _startPinging();
    _setState(LinkState.connected, welcome.hostName);
  }

  // -------------------------------------------------------------------------
  // Pairing
  // -------------------------------------------------------------------------

  void submitPin(String pin) {
    pinRejected = false;
    _send(proto.PairRequest(
      pin: pin,
      deviceName: deviceName,
      platform: 'android',
    ));
    notifyListeners();
  }

  // -------------------------------------------------------------------------
  // Outbound
  // -------------------------------------------------------------------------

  /// Pointer motion is accumulated and flushed on a fixed cadence. A finger
  /// dragging across the glass produces far more touch events than the desktop
  /// can usefully consume, and sending each one separately adds latency rather
  /// than smoothness.
  double _pendingDx = 0;
  double _pendingDy = 0;
  Timer? _flushTimer;

  static const _flushInterval = Duration(milliseconds: 8);

  void move(double dx, double dy) {
    _pendingDx += dx;
    _pendingDy += dy;
    _flushTimer ??= Timer.periodic(_flushInterval, (_) => _flushMove());
  }

  void _flushMove() {
    if (_pendingDx == 0 && _pendingDy == 0) {
      // Idle: stop the timer until the finger moves again.
      _flushTimer?.cancel();
      _flushTimer = null;
      return;
    }
    _send(proto.MouseMove(_pendingDx, _pendingDy));
    _pendingDx = 0;
    _pendingDy = 0;
  }

  void click(proto.MouseButton button, {int count = 1}) =>
      _send(proto.MouseClick(button, count: count));

  void setButton(proto.MouseButton button, {required bool pressed}) {
    // Flush queued motion first so a click lands where the finger actually is.
    _flushMove();
    _send(proto.MouseButtonEvent(button, pressed: pressed));
  }

  void scroll(double dx, double dy) => _send(proto.ScrollCommand(dx, dy));

  void slide(proto.SlideAction action) => _send(proto.SlideCommand(action));

  void volume(proto.VolumeAction action, {double? level}) =>
      _send(proto.VolumeCommand(action, level: level));

  void media(proto.MediaAction action) => _send(proto.MediaCommand(action));

  void pointer({
    required bool visible,
    required proto.PointerStyle style,
    required double size,
  }) =>
      _send(proto.PointerCommand(visible: visible, style: style, size: size));

  void dnd({required bool enabled}) => _send(proto.DndCommand(enabled: enabled));

  void typeText(String text) => _send(proto.TypeText(text));

  void key(proto.SpecialKey key) => _send(proto.KeyPress(key));

  void _send(proto.ClientMessage message) {
    final socket = _socket;
    if (socket == null) return;
    try {
      socket.add(proto.Codec.encodeClient(message));
    } on Object {
      _onDropped();
    }
  }

  // -------------------------------------------------------------------------
  // Keepalive and reconnection
  // -------------------------------------------------------------------------

  void _startPinging() {
    _pingTimer?.cancel();
    _pingTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      _pingSeq++;
      _pingSentAt = DateTime.now();
      _send(proto.Ping(_pingSeq));
    });
  }

  void _onDropped() {
    if (_intentionalDisconnect) return;
    _socket = null;
    _pingTimer?.cancel();
    latencyMs = null;
    _setState(LinkState.failed, 'Connection lost');
    _scheduleReconnect();
  }

  /// Backs off gently, then keeps retrying slowly — walking out of Wi-Fi range
  /// mid-talk should recover on its own when you walk back.
  void _scheduleReconnect() {
    if (_intentionalDisconnect) return;
    _reconnectTimer?.cancel();

    final address = _pendingAddress;
    if (address == null) return;

    _reconnectAttempts++;
    final delay = Duration(
      milliseconds: (400 * _reconnectAttempts).clamp(400, 5000),
    );

    _reconnectTimer = Timer(delay, () {
      final saved =
          _pendingHostId == null ? null : storage.hostById(_pendingHostId!);
      _connect(
        address: address,
        port: _pendingPort,
        hostId: _pendingHostId,
        hostName: _pendingHostName,
        token: saved?.token,
      );
    });
  }

  Future<void> disconnect() async {
    _intentionalDisconnect = true;
    await _teardown();
    currentHost = null;
    _setState(LinkState.idle, null);
  }

  Future<void> _teardown() async {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _pingTimer?.cancel();
    _pingTimer = null;
    _flushTimer?.cancel();
    _flushTimer = null;
    _pendingDx = 0;
    _pendingDy = 0;
    latencyMs = null;

    await _subscription?.cancel();
    _subscription = null;
    await _socket?.close();
    _socket = null;
  }

  void _setState(LinkState state, String? message) {
    _state = state;
    this.message = message;
    notifyListeners();
  }

  @override
  void dispose() {
    _intentionalDisconnect = true;
    _teardown();
    super.dispose();
  }
}

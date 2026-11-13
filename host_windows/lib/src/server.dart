import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:mousely_protocol/mousely_protocol.dart' as proto;

import 'audit_log.dart';
import 'claude_windows.dart';
import 'focus_detector.dart';
import 'gamepad.dart';
import 'input_engine.dart';
import 'net_interfaces.dart';
import 'notification_controller.dart';
import 'pairing_store.dart';
import 'tls_identity.dart';
import 'volume_controller.dart';

const String hostVersion = '2.0.0';

/// A phone with an authenticated control session.
///
/// A client only exists once its bearer token has been accepted on the HTTP
/// upgrade, so there is no such thing as an unauthenticated one.
class ConnectedClient {
  ConnectedClient({
    required this.socket,
    required this.remoteAddress,
    required this.device,
    required this.presentedToken,
  });

  final WebSocket socket;
  final String remoteAddress;
  final PairedDevice device;

  /// The token this session authenticated with, kept valid as the fallback
  /// while the phone switches to the next one.
  final String presentedToken;

  final DateTime connectedAt = DateTime.now();

  String get deviceName => device.name;

  /// False until the phone's hello has been processed. Nothing else is acted
  /// on before then.
  bool ready = false;

  Timer? helloTimer;
  Timer? focusTimer;

  /// Centres the gamepad if the phone stops sending while a stick is held.
  Timer? padWatchdog;

  /// The last focus answer this phone was told about, so it only hears about
  /// changes. Null until the first click, which always reports.
  bool? lastKeyboardHint;

  int _badFrames = 0;
  int _frames = 0;
  int _motionFrames = 0;

  // A token bucket: a finger produces at most a few hundred frames a second,
  // so anything far beyond that is not a person using a trackpad.
  static const _burst = 900.0;
  static const _perSecond = 900.0;
  double _tokens = _burst;
  DateTime _refilledAt = DateTime.now();
  int _dropped = 0;

  bool _allowFrame() {
    final now = DateTime.now();
    final elapsed = now.difference(_refilledAt).inMicroseconds / 1e6;
    _refilledAt = now;
    _tokens = min(_burst, _tokens + elapsed * _perSecond);
    if (_tokens < 1) {
      _dropped++;
      return false;
    }
    _tokens -= 1;
    return true;
  }

  void send(proto.HostMessage message) {
    try {
      socket.add(proto.Codec.encodeHost(message));
    } on Object {
      // The socket is closing; the done handler will clean this client up.
    }
  }
}

/// A phone waiting on the pairing channel.
class _PairSocket {
  _PairSocket(this.socket, this.remoteAddress);

  final WebSocket socket;
  final String remoteAddress;

  void send(proto.HostMessage message) {
    try {
      socket.add(proto.Codec.encodeHost(message));
    } on Object {
      // Closing.
    }
  }
}

/// A phone that typed the right code and now needs a click on the PC.
class PairApproval {
  PairApproval._(this._socket, this._request);

  final _PairSocket _socket;
  final proto.PairRequest _request;

  String get deviceName => _request.deviceName;
  String get platform => _request.platform;
  String get remoteAddress => _socket.remoteAddress;
}

/// The short period, opened by the user on the PC, in which a phone may pair.
class PairingWindow {
  PairingWindow._({
    required this.secret,
    required this.pin,
    required this.code,
    required this.expiresAt,
  });

  /// One-time secret embedded in the QR code.
  final String secret;

  /// The PIN half of [code].
  final String pin;

  /// The ten digits to type when scanning is not possible.
  final String code;

  final DateTime expiresAt;

  /// Wrong answers left across *all* connections. Opening new connections
  /// buys an attacker nothing; running out closes the window.
  int attemptsLeft = MouselyServer.pairingAttempts;

  PairApproval? pending;

  bool get expired => DateTime.now().isAfter(expiresAt);

  Duration get remaining {
    final left = expiresAt.difference(DateTime.now());
    return left.isNegative ? Duration.zero : left;
  }
}

/// Once-a-second numbers for the host panel, so "is it smooth?" has an answer.
class LiveStats {
  const LiveStats({
    this.framesPerSecond = 0,
    this.motionPerSecond = 0,
    this.injectMicrosAverage = 0,
  });

  /// Everything received from the phone in the last second.
  final int framesPerSecond;

  /// Of those, cursor and scroll motion.
  final int motionPerSecond;

  /// Average time spent inside SendInput per call.
  final double injectMicrosAverage;
}

class _Listener {
  _Listener(this.address, this.http);
  final String address;
  final HttpServer http;
  RawDatagramSocket? beacon;
}

class _Offender {
  int failures = 0;
  DateTime lastFailure = DateTime.now();
  DateTime? blockedUntil;
}

/// The Mousely host: a discovery beacon, an encrypted control channel, and the
/// dispatch layer that turns phone commands into real input on this PC.
///
/// Its job, as much as moving the cursor, is refusing everyone who is not a
/// phone its owner paired:
///
/// * it only listens on the adapters [applySelection] allows;
/// * every byte is TLS, under a certificate the phone pinned while pairing;
/// * the control channel will not even upgrade without a valid bearer token;
/// * pairing is impossible unless the user has just opened it on the PC.
class MouselyServer extends ChangeNotifier {
  MouselyServer({
    required this.store,
    required this.input,
    required this.notifications,
    required this.identity,
    this.volume,
    NetworkProbe? probe,
    AuditLog? log,
    this.bindOverride,
  }) : probe = probe ?? NetworkProbe(),
       log = log ?? AuditLog.memory();

  final PairingStore store;
  final InputEngine input;
  final NotificationController notifications;
  final VolumeController? volume;
  final TlsIdentity identity;
  final NetworkProbe probe;
  final AuditLog log;

  /// Listen on exactly these addresses instead of probing the network. Tests
  /// use this to stay on loopback.
  final List<InternetAddress>? bindOverride;

  static const pairingDuration = Duration(minutes: 2);
  static const pairingAttempts = 5;
  static const _maxPairSockets = 3;
  static const _helloDeadline = Duration(seconds: 5);
  static const _maxTextLength = 2000;
  static const _maxBadFrames = 10;
  static const _maxDroppedFrames = 5000;
  static const _maxDelta = 5000.0;

  final Map<String, _Listener> _listeners = {};
  Timer? _networkTimer;
  Timer? _statsTimer;

  /// Updated once a second while a phone is connected.
  final ValueNotifier<LiveStats> stats = ValueNotifier(const LiveStats());
  Timer? _beaconTimer;
  Timer? _pairingTimer;

  FocusDetector? _focus;

  /// The phone's gamepad, as a virtual Xbox controller or keyboard keys.
  late final GamepadOutput gamepad = GamepadOutput(input);

  /// Finds and focuses Claude Desktop and Claude Code windows.
  final ClaudeWindowFinder claude = ClaudeWindowFinder();

  /// Focus does not land the instant the click is injected, so the check waits
  /// for the application to finish reacting. Long enough for a browser to move
  /// focus into an input, short enough to feel immediate.
  static const _focusSettleDelay = Duration(milliseconds: 180);

  final List<ConnectedClient> _clients = [];
  final List<_PairSocket> _pairSockets = [];
  final Map<String, _Offender> _offenders = {};

  /// Phones currently in control.
  List<ConnectedClient> get clients =>
      List.unmodifiable(_clients.where((c) => c.ready));

  PairingWindow? _pairing;

  /// The open pairing window, or null when pairing is closed.
  PairingWindow? get pairing {
    final window = _pairing;
    return window == null || window.expired ? null : window;
  }

  /// Every adapter found, with why each is or is not being listened on.
  List<HostInterface> interfaces = [];

  /// Addresses the host is actually listening on.
  List<String> get localAddresses => _listeners.keys.toList();

  String? _lastError;
  String? get lastError => _lastError;

  bool _started = false;
  bool _disposed = false;
  bool _syncing = false;

  /// [stop] runs during disposal and notifies as it tears connections down,
  /// which a plain [notifyListeners] would reject. Everything here notifies
  /// through this instead so shutdown stays quiet.
  void _notify() {
    if (_disposed) return;
    notifyListeners();
  }

  bool get running => _listeners.isNotEmpty;

  bool get paused => store.settings.paused;

  int get port => store.settings.port;

  /// Called when the digital pointer is toggled, so the overlay can react.
  void Function(bool visible, proto.PointerStyle style, double size)?
  onPointerChanged;

  /// Called when a phone takes control, so the shell can show a notification.
  void Function(ConnectedClient client)? onClientConnected;

  /// Called when a typed code was correct and a click on the PC is needed, so
  /// the shell can bring the window forward.
  void Function(PairApproval approval)? onApprovalNeeded;

  static final _random = Random.secure();

  // -------------------------------------------------------------------------
  // Lifecycle
  // -------------------------------------------------------------------------

  Future<void> start() async {
    await stop();
    _started = true;
    _lastError = null;

    await store.pruneExpired();

    // Spawning the UI Automation worker can fail on a locked-down machine;
    // that only costs the automatic keyboard, so it must not stop the server.
    try {
      _focus ??= await FocusDetector.create();
    } on Object {
      _focus = null;
    }

    await _syncListeners();

    // Networks come and go: the laptop changes Wi-Fi, a VPN connects. Keeping
    // the listeners in step with reality is what stops the host announcing an
    // address it no longer has, or lingering on a network it should not be on.
    if (bindOverride == null) {
      _networkTimer = Timer.periodic(
        const Duration(seconds: 5),
        (_) => unawaited(_syncListeners()),
      );
    }
    _beaconTimer = Timer.periodic(proto.discoveryInterval, (_) => _broadcast());
    _broadcast();
    _statsTimer = Timer.periodic(const Duration(seconds: 1), (_) => _sample());

    _notify();
  }

  void _sample() {
    var frames = 0;
    var motion = 0;
    for (final client in _clients) {
      frames += client._frames;
      motion += client._motionFrames;
      client
        .._frames = 0
        .._motionFrames = 0;
    }
    final calls = input.injectCalls;
    final micros = input.injectMicros;
    input
      ..injectCalls = 0
      ..injectMicros = 0;
    final next = LiveStats(
      framesPerSecond: frames,
      motionPerSecond: motion,
      injectMicrosAverage: calls == 0 ? 0 : micros / calls,
    );
    final last = stats.value;
    if (next.framesPerSecond != last.framesPerSecond ||
        next.injectMicrosAverage != last.injectMicrosAverage) {
      stats.value = next;
    }
  }

  Future<void> stop() async {
    _started = false;
    _networkTimer?.cancel();
    _networkTimer = null;
    _beaconTimer?.cancel();
    _beaconTimer = null;
    _statsTimer?.cancel();
    _statsTimer = null;

    _closePairing(silent: true);

    for (final client in _clients.toList()) {
      _dropClient(client, close: true);
    }

    for (final listener in _listeners.values.toList()) {
      await _closeListener(listener);
    }
    _listeners.clear();

    input.releaseAll();
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stop());
    stats.dispose();
    _focus?.dispose();
    _focus = null;
    super.dispose();
  }

  /// The master switch. Pausing drops every phone and stops listening and
  /// announcing altogether; nothing can connect until it is resumed here.
  Future<void> setPaused(bool value) async {
    if (store.settings.paused == value) return;
    store.settings.paused = value;
    await store.save();
    log.info(value ? 'paused' : 'resumed');
    if (value) {
      _closePairing(silent: true);
      for (final client in _clients.toList()) {
        _dropClient(client, close: true);
      }
    }
    await _syncListeners();
    _notify();
  }

  /// Re-reads the adapters now, after a settings change.
  Future<void> refreshNetwork() => _syncListeners();

  // -------------------------------------------------------------------------
  // Listening
  // -------------------------------------------------------------------------

  Future<void> _syncListeners() async {
    if (!_started || _syncing) return;
    _syncing = true;
    try {
      final List<String> wanted;
      final override = bindOverride;
      if (override != null) {
        wanted = paused ? [] : [for (final a in override) a.address];
      } else {
        final found = await probe.list();
        applySelection(found, store.settings);
        final changed = !_sameInterfaces(interfaces, found);
        interfaces = found;
        wanted = paused
            ? []
            : [
                for (final i in found)
                  if (i.listening) i.address,
              ];
        if (changed) _notify();
      }
      if (!_started) return;

      var changed = false;
      for (final address in _listeners.keys.toList()) {
        if (wanted.contains(address)) continue;
        final listener = _listeners.remove(address)!;
        await _closeListener(listener);
        // Phones that came in through an adapter we no longer trust go too.
        for (final client in _clients.toList()) {
          if (client.socket.closeCode == null &&
              _clientListener[client] == address) {
            _dropClient(client, close: true);
          }
        }
        log.info('stopped listening', address);
        changed = true;
      }

      for (final address in wanted) {
        if (_listeners.containsKey(address)) continue;
        try {
          final http = await HttpServer.bindSecure(
            InternetAddress(address),
            port,
            identity.serverContext,
          );
          // Nothing legitimate idles on a half-open HTTP connection.
          http.idleTimeout = const Duration(seconds: 10);
          final listener = _Listener(address, http);
          _listeners[address] = listener;
          http.listen(
            (request) => unawaited(_handleRequest(request, address)),
            onError: (Object _) {},
          );
          await _openBeacon(listener);
          log.info('listening', '$address:$port');
          _lastError = null;
          changed = true;
        } on SocketException catch (e) {
          _lastError =
              'Could not listen on $address:$port: '
              '${e.osError?.message ?? e.message}';
          changed = true;
        } on Object catch (e) {
          _lastError = 'Could not start the secure listener: $e';
          changed = true;
        }
      }

      if (changed) {
        // An invite lists the addresses to try, so it must follow them.
        _notify();
      }
    } finally {
      _syncing = false;
    }
  }

  static bool _sameInterfaces(List<HostInterface> a, List<HostInterface> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].address != b[i].address ||
          a[i].name != b[i].name ||
          a[i].status != b[i].status ||
          a[i].category != b[i].category) {
        return false;
      }
    }
    return true;
  }

  Future<void> _closeListener(_Listener listener) async {
    listener.beacon?.close();
    listener.beacon = null;
    try {
      await listener.http.close(force: true);
    } on Object {
      // Already gone.
    }
  }

  final Map<ConnectedClient, String> _clientListener = {};

  // -------------------------------------------------------------------------
  // Discovery
  // -------------------------------------------------------------------------

  Future<void> _openBeacon(_Listener listener) async {
    // Loopback has nobody to announce to.
    if (InternetAddress(listener.address).isLoopback) return;
    try {
      // Bound to this adapter's own address so the broadcast leaves through
      // this adapter and arrives from the address the phone should dial.
      final socket = await RawDatagramSocket.bind(
        InternetAddress(listener.address),
        0,
      );
      socket.broadcastEnabled = true;
      // Never read: this socket only talks.
      socket.readEventsEnabled = false;
      listener.beacon = socket;
    } on Object {
      // Discovery is a convenience; pairing by QR code still works without it.
    }
  }

  void _broadcast() {
    final open = pairing != null;
    final payload = utf8.encode(
      proto.HostBeacon.encodePayload(
        hostId: store.hostId,
        port: port,
        protocol: proto.protocolVersion,
        // The PC's name is only announced while its owner is pairing a phone.
        hostName: open ? Platform.localHostname : null,
        pairingOpen: open,
      ),
    );
    for (final listener in _listeners.values) {
      try {
        listener.beacon?.send(
          payload,
          InternetAddress('255.255.255.255'),
          proto.discoveryPort,
        );
      } on Object {
        // One adapter refusing broadcast should not stop the others.
      }
    }
  }

  // -------------------------------------------------------------------------
  // Pairing window
  // -------------------------------------------------------------------------

  /// Opens pairing for [pairingDuration]. Only ever called from the PC's own
  /// UI — there is no way to open it over the network.
  PairingWindow openPairing() {
    _closePairing(silent: true);
    final pin = List.generate(
      proto.PairingCode.pinLength,
      (_) => _random.nextInt(10),
    ).join();
    final window = PairingWindow._(
      secret: _randomToken(16),
      pin: pin,
      code: proto.PairingCode.compose(pin, identity.fingerprint),
      expiresAt: DateTime.now().add(pairingDuration),
    );
    _pairing = window;
    _pairingTimer = Timer(pairingDuration, () {
      if (identical(_pairing, window)) {
        log.info('pairing window expired');
        _closePairing();
      }
    });
    log.info('pairing window opened');
    _broadcast();
    _notify();
    return window;
  }

  void closePairing() => _closePairing();

  void _closePairing({bool silent = false}) {
    _pairingTimer?.cancel();
    _pairingTimer = null;
    final had = _pairing != null;
    _pairing = null;
    for (final socket in _pairSockets.toList()) {
      socket.send(const proto.PairFailed(proto.PairFailure.closed));
      unawaited(socket.socket.close());
    }
    _pairSockets.clear();
    if (had && !silent) {
      _broadcast();
      _notify();
    }
  }

  /// What the QR code encodes, or null while pairing is closed or the host is
  /// not listening anywhere.
  proto.PairingInvite? get invite {
    final window = pairing;
    if (window == null || _listeners.isEmpty) return null;
    return proto.PairingInvite(
      hostId: store.hostId,
      hostName: Platform.localHostname,
      addresses: localAddresses,
      port: port,
      fingerprint: identity.fingerprint,
      secret: window.secret,
    );
  }

  /// The user clicked "Allow" for the phone that typed the code.
  Future<void> approvePairing() async {
    final approval = _pairing?.pending;
    if (approval == null) return;
    await _completePairing(approval._socket, approval._request);
  }

  /// The user clicked "Deny".
  void denyPairing() {
    final window = _pairing;
    final approval = window?.pending;
    if (window == null || approval == null) return;
    window.pending = null;
    approval._socket.send(const proto.PairFailed(proto.PairFailure.denied));
    unawaited(approval._socket.socket.close());
    log.warn(
      'pairing denied',
      '${approval.deviceName} ${approval.remoteAddress}',
    );
    _closePairing();
  }

  // -------------------------------------------------------------------------
  // Refusing strangers
  // -------------------------------------------------------------------------

  bool _blocked(String ip) {
    final until = _offenders[ip]?.blockedUntil;
    return until != null && DateTime.now().isBefore(until);
  }

  /// Records a refused attempt. A handful are forgiven; after that each one
  /// doubles how long that address is ignored, up to ten minutes.
  void _strike(String ip) {
    if (_offenders.length > 256) {
      final cutoff = DateTime.now().subtract(const Duration(minutes: 15));
      _offenders.removeWhere((_, o) => o.lastFailure.isBefore(cutoff));
      if (_offenders.length > 256) _offenders.clear();
    }
    final offender = _offenders.putIfAbsent(ip, _Offender.new);
    final now = DateTime.now();
    if (now.difference(offender.lastFailure) > const Duration(minutes: 10)) {
      offender.failures = 0;
    }
    offender
      ..failures += 1
      ..lastFailure = now;
    if (offender.failures >= 5) {
      final seconds = min(600, 15 * (1 << min(6, offender.failures - 5)));
      offender.blockedUntil = now.add(Duration(seconds: seconds));
      if (offender.failures == 5) {
        log.warn('address temporarily blocked', ip);
      }
    }
  }

  Future<void> _refuse(HttpRequest request, int status) async {
    try {
      // No body and no banner: a refusal says nothing about what this is.
      request.response.statusCode = status;
      request.response.headers
        ..removeAll(HttpHeaders.serverHeader)
        ..set(HttpHeaders.connectionHeader, 'close');
      await request.response.close();
    } on Object {
      // The other side already hung up.
    }
  }

  Future<void> _handleRequest(HttpRequest request, String listener) async {
    final ip = request.connectionInfo?.remoteAddress.address ?? '?';

    if (paused || _blocked(ip)) {
      await _refuse(request, HttpStatus.tooManyRequests);
      return;
    }

    // Browsers attach an Origin header to every WebSocket they open and the
    // app never does. Refusing it means a web page open on this very PC
    // cannot be used as a stepping stone to reach the host.
    if (request.headers.value('origin') != null) {
      _strike(ip);
      log.warn('refused browser request', ip);
      await _refuse(request, HttpStatus.forbidden);
      return;
    }

    final path = request.uri.path;
    final upgrade = WebSocketTransformer.isUpgradeRequest(request);

    if (path == proto.pairingPath && upgrade) {
      await _acceptPairing(request, ip);
    } else if (path == proto.controlPath && upgrade) {
      await _acceptControl(request, ip, listener);
    } else {
      _strike(ip);
      await _refuse(request, HttpStatus.notFound);
    }
  }

  // -------------------------------------------------------------------------
  // Pairing channel
  // -------------------------------------------------------------------------

  Future<void> _acceptPairing(HttpRequest request, String ip) async {
    // Outside the window this endpoint does not exist at all.
    if (pairing == null) {
      await _refuse(request, HttpStatus.notFound);
      return;
    }
    if (_pairSockets.length >= _maxPairSockets) {
      await _refuse(request, HttpStatus.serviceUnavailable);
      return;
    }

    final WebSocket socket;
    try {
      socket = await WebSocketTransformer.upgrade(
        request,
        compression: CompressionOptions.compressionOff,
      );
    } on Object {
      return;
    }

    final pair = _PairSocket(socket, ip);
    _pairSockets.add(pair);

    void gone() {
      _pairSockets.remove(pair);
      final window = _pairing;
      if (window != null && identical(window.pending?._socket, pair)) {
        window.pending = null;
        _notify();
      }
    }

    socket.listen(
      (dynamic data) => _handlePairFrame(pair, data),
      onError: (Object _) => gone(),
      onDone: gone,
      cancelOnError: true,
    );
  }

  void _handlePairFrame(_PairSocket pair, dynamic data) {
    final proto.ClientMessage message;
    try {
      if (data is! String) throw proto.ProtocolError('expected text');
      message = proto.Codec.decodeClient(data);
    } on proto.ProtocolError {
      _strike(pair.remoteAddress);
      unawaited(pair.socket.close());
      return;
    }

    // The pairing channel understands exactly one thing.
    if (message is! proto.PairRequest) {
      _strike(pair.remoteAddress);
      unawaited(pair.socket.close());
      return;
    }

    final window = pairing;
    if (window == null) {
      pair.send(const proto.PairFailed(proto.PairFailure.closed));
      unawaited(pair.socket.close());
      return;
    }

    if (message.version != proto.protocolVersion) {
      pair.send(
        proto.HostError(
          'This phone speaks protocol v${message.version}, but the host speaks '
          'v${proto.protocolVersion}. Update both apps.',
        ),
      );
      unawaited(pair.socket.close());
      return;
    }

    if (!_validDeviceId(message.deviceId)) {
      pair.send(const proto.PairFailed(proto.PairFailure.rejected));
      unawaited(pair.socket.close());
      return;
    }

    if (window.attemptsLeft <= 0) {
      pair.send(const proto.PairFailed(proto.PairFailure.tooManyAttempts));
      unawaited(pair.socket.close());
      return;
    }

    final secret = message.secret;
    final pin = message.pin;

    // The QR path: a long one-time secret read off this PC's own screen.
    if (secret != null) {
      if (proto.constantTimeEquals(secret, window.secret)) {
        unawaited(_completePairing(pair, message));
      } else {
        _wrongAnswer(pair, window, 'wrong secret');
      }
      return;
    }

    // The typed path: a short PIN, so it also needs a click on the PC.
    if (pin != null) {
      if (!proto.constantTimeEquals(pin, window.pin)) {
        _wrongAnswer(pair, window, 'wrong code');
        return;
      }
      if (window.pending != null) {
        pair.send(const proto.PairFailed(proto.PairFailure.rejected));
        return;
      }
      final approval = PairApproval._(pair, _sanitised(message));
      window.pending = approval;
      pair.send(const proto.PairPending());
      log.info(
        'pairing awaiting approval',
        '${approval.deviceName} ${pair.remoteAddress}',
      );
      onApprovalNeeded?.call(approval);
      _notify();
      return;
    }

    pair.send(const proto.PairFailed(proto.PairFailure.rejected));
    unawaited(pair.socket.close());
  }

  void _wrongAnswer(_PairSocket pair, PairingWindow window, String what) {
    window.attemptsLeft--;
    _strike(pair.remoteAddress);
    log.warn('pairing attempt failed', '$what from ${pair.remoteAddress}');
    pair.send(
      proto.PairFailed(
        proto.PairFailure.wrongPin,
        attemptsLeft: window.attemptsLeft,
      ),
    );
    if (window.attemptsLeft <= 0) {
      // Out of guesses: the window shuts for everyone, and a new one — with a
      // new code — has to be opened by hand on the PC.
      log.warn('pairing window closed', 'too many wrong codes');
      _closePairing();
    } else {
      _notify();
    }
  }

  Future<void> _completePairing(_PairSocket pair, proto.PairRequest raw) async {
    final window = _pairing;
    if (window == null) return;
    // Taking the window down first makes a second, simultaneous correct answer
    // find nothing to pair against.
    _pairingTimer?.cancel();
    _pairingTimer = null;
    _pairing = null;
    _pairSockets.remove(pair);

    final request = _sanitised(raw);
    final token = await store.pairDevice(
      id: request.deviceId,
      name: request.deviceName,
      platform: request.platform,
      address: pair.remoteAddress,
    );

    // Any session the same phone still had open belonged to its old pairing.
    for (final client in _clients.toList()) {
      if (client.device.id == request.deviceId) {
        _dropClient(client, close: true);
      }
    }

    pair.send(
      proto.Welcome(
        token: token,
        hostId: store.hostId,
        hostName: Platform.localHostname,
        hostVersion: hostVersion,
      ),
    );
    log.info('paired', '${request.deviceName} ${pair.remoteAddress}');
    _offenders.remove(pair.remoteAddress);

    // The phone reconnects on the control channel with its new token.
    unawaited(pair.socket.close());
    _closePairing(silent: true);
    _broadcast();
    _notify();
  }

  static bool _validDeviceId(String id) =>
      id.length >= 8 &&
      id.length <= 64 &&
      RegExp(r'^[A-Za-z0-9_\-=]+$').hasMatch(id);

  /// Names come from the other side and end up on screen and in the log.
  static String _cleanLabel(String raw, String fallback) {
    final cleaned = raw
        .replaceAll(
          RegExp('[\x00-\x1f\x7f\u200b-\u200f\u202a-\u202e\u2066-\u2069]'),
          '',
        )
        .trim();
    if (cleaned.isEmpty) return fallback;
    return cleaned.length > 40 ? cleaned.substring(0, 40) : cleaned;
  }

  static proto.PairRequest _sanitised(proto.PairRequest r) => proto.PairRequest(
    deviceName: _cleanLabel(r.deviceName, 'Phone'),
    platform: _cleanLabel(r.platform, 'unknown'),
    deviceId: r.deviceId,
  );

  // -------------------------------------------------------------------------
  // Control channel
  // -------------------------------------------------------------------------

  static String? _bearer(HttpRequest request) {
    final header = request.headers.value(HttpHeaders.authorizationHeader);
    if (header == null || header.length > 200) return null;
    const prefix = 'Bearer ';
    return header.startsWith(prefix) ? header.substring(prefix.length) : null;
  }

  Future<void> _acceptControl(
    HttpRequest request,
    String ip,
    String listener,
  ) async {
    // Authentication happens here, on the plain HTTP request, before any
    // WebSocket exists. Someone without a token never gets a channel to send
    // frames down, well-formed or otherwise.
    final token = _bearer(request);
    final device = token == null ? null : store.deviceForToken(token);
    if (token == null || device == null) {
      _strike(ip);
      log.warn('refused connection', 'no valid token from $ip');
      await _refuse(request, HttpStatus.unauthorized);
      return;
    }

    final others = _clients.where((c) => c.device.id != device.id).length;
    if (others >= store.settings.maxControllers) {
      log.warn(
        'refused connection',
        '${device.name}: another phone is in control',
      );
      await _refuse(request, HttpStatus.conflict);
      return;
    }

    final WebSocket socket;
    try {
      socket = await WebSocketTransformer.upgrade(
        request,
        compression: CompressionOptions.compressionOff,
      );
    } on Object {
      return;
    }

    // A phone that silently fell off the network stops answering pings, and
    // dart:io closes the socket for us — no ghost sessions holding a slot.
    socket.pingInterval = const Duration(seconds: 5);

    // One session per phone: a reconnect replaces whatever was there before.
    for (final existing in _clients.toList()) {
      if (existing.device.id == device.id) _dropClient(existing, close: true);
    }

    final client = ConnectedClient(
      socket: socket,
      remoteAddress: ip,
      device: device,
      presentedToken: token,
    );
    _clients.add(client);
    _clientListener[client] = listener;
    _offenders.remove(ip);

    client.helloTimer = Timer(_helloDeadline, () {
      if (!client.ready) _dropClient(client, close: true);
    });

    socket.listen(
      (dynamic data) => _handleFrame(client, data),
      onError: (Object _) => _dropClient(client),
      onDone: () => _dropClient(client),
      cancelOnError: true,
    );
  }

  void _dropClient(ConnectedClient client, {bool close = false}) {
    if (close) {
      try {
        unawaited(client.socket.close());
      } on Object {
        // Already closed.
      }
    }
    if (!_clients.remove(client)) return;
    _clientListener.remove(client);
    client.helloTimer?.cancel();
    client.focusTimer?.cancel();
    client.padWatchdog?.cancel();

    // A phone that vanishes mid-drag must not leave the button held down,
    // nor a gamepad stick pushed.
    gamepad.release();
    input.releaseAll();

    if (client.ready) {
      log.info('disconnected', '${client.deviceName} ${client.remoteAddress}');
    }

    // The on-screen pointer turns this window into a click-through overlay.
    // With nobody left to switch it off, it has to come down by itself.
    if (_pointerVisible && !_clients.any((c) => c.ready)) {
      _pointerVisible = false;
      onPointerChanged?.call(false, proto.PointerStyle.dot, 0.5);
    }
    _notify();
  }

  void _handleFrame(ConnectedClient client, dynamic data) {
    if (!client._allowFrame()) {
      if (client._dropped > _maxDroppedFrames) {
        log.warn('disconnected flood', client.deviceName);
        _dropClient(client, close: true);
      }
      return;
    }

    client._frames++;
    final proto.ClientMessage message;
    try {
      message = switch (data) {
        String() => proto.Codec.decodeClient(data),
        // Motion arrives as compact binary frames.
        List<int>() => proto.Codec.decodeClientBinary(data),
        _ => throw proto.ProtocolError('unexpected frame type'),
      };
    } on proto.ProtocolError catch (e) {
      if (++client._badFrames > _maxBadFrames) {
        log.warn('disconnected malformed', client.deviceName);
        _dropClient(client, close: true);
      } else {
        client.send(proto.HostError(e.message));
      }
      return;
    }

    if (!client.ready) {
      if (message is proto.Hello) {
        unawaited(_handleHello(client, message));
      }
      return;
    }

    final device = client.device;
    bool may(Permission permission) => device.allows(permission);

    switch (message) {
      case proto.Hello():
      case proto.PairRequest():
        // Neither means anything on an established session.
        break;
      case proto.MouseMove():
        if (!may(Permission.pointer)) return;
        client._motionFrames++;
        final dx = _delta(message.dx), dy = _delta(message.dy);
        if (dx != null && dy != null) {
          input.moveRelative(dx, dy, interval: message.interval);
        }
      case proto.MouseButtonEvent():
        if (!may(Permission.pointer)) return;
        input.setButton(message.button, pressed: message.pressed);
        // The end of a drag can also land in a text field.
        if (message.button == proto.MouseButton.left && !message.pressed) {
          _scheduleFocusCheck(client);
        }
      case proto.MouseClick():
        if (!may(Permission.pointer)) return;
        input.click(message.button, count: message.count.clamp(1, 3));
        if (message.button == proto.MouseButton.left) {
          _scheduleFocusCheck(client);
        }
      case proto.ScrollCommand():
        if (!may(Permission.pointer)) return;
        client._motionFrames++;
        final dx = _delta(message.dx), dy = _delta(message.dy);
        if (dx != null && dy != null) input.scroll(dx, dy);
      case proto.SlideCommand():
        if (!may(Permission.presentation)) return;
        input.slide(message.action);
      case proto.VolumeCommand():
        if (!may(Permission.system)) return;
        _handleVolume(message);
      case proto.MediaCommand():
        if (!may(Permission.presentation)) return;
        input.media(message.action);
      case proto.PointerCommand():
        if (!may(Permission.presentation)) return;
        final size = message.size.isFinite ? message.size.clamp(0.0, 1.0) : 0.5;
        // Record the new state before broadcasting, otherwise the state pushed
        // to the phone still describes the previous frame.
        _pointerVisible = message.visible;
        onPointerChanged?.call(message.visible, message.style, size);
        _broadcastState();
      case proto.DndCommand():
        if (!may(Permission.system)) return;
        notifications.setSilenced(message.enabled);
        _broadcastState();
      case proto.TypeText():
        if (!may(Permission.keyboard)) return;
        if (message.text.length > _maxTextLength) {
          client.send(const proto.HostError('That is too much text at once.'));
          return;
        }
        input.typeText(message.text);
      case proto.KeyPress():
        if (!may(Permission.keyboard)) return;
        input.special(message.key);
      case proto.GestureCommand():
        if (!may(Permission.pointer)) return;
        input.gesture(message.action);
      case proto.ZoomCommand():
        if (!may(Permission.pointer)) return;
        if (message.amount.isFinite) input.zoom(message.amount.clamp(-10, 10));
      case proto.FeelSettings():
        // The phone owns how the pointer feels; clamp to sane bounds.
        if (message.acceleration.isFinite) {
          input.acceleration = message.acceleration.clamp(0.0, 1.2);
        }
        if (message.scrollSpeed.isFinite) {
          input.scrollSpeed = message.scrollSpeed.clamp(0.3, 3.0);
        }
        input.naturalScrolling = message.naturalScrolling;
      case proto.GamepadState():
        if (!may(Permission.pointer)) return;
        client.padWatchdog?.cancel();
        gamepad.apply(message);
        if (message.isAnalogActive || !message.isNeutral) {
          // The phone streams state while anything is held. Silence means it
          // went away mid-press: let go rather than run forever.
          client.padWatchdog = Timer(_padTimeout, () {
            gamepad.apply(const proto.GamepadState());
          });
        }
      case proto.RemoteCommand():
        if (!may(Permission.presentation)) return;
        input.remote(message.action);
      case proto.ClaudeCommand():
        if (!may(Permission.keyboard)) return;
        unawaited(_handleClaude(client, message));
      case proto.Ping():
        client.send(proto.Pong(message.seq));
    }
  }

  /// A held button or stick is re-sent at least this often by the phone.
  static const _padTimeout = Duration(milliseconds: 600);

  Future<void> _handleClaude(
    ConnectedClient client,
    proto.ClaudeCommand command,
  ) async {
    void sendList() {
      final windows = claude.find();
      final front = claude.foreground;
      client.send(
        proto.ClaudeWindows([
          for (final w in windows)
            proto.ClaudeWindowInfo(
              id: w.id,
              kind: w.kind,
              title: w.title.length > 120 ? w.title.substring(0, 120) : w.title,
              active: w.handle == front,
            ),
        ]),
      );
    }

    if (command.action == proto.ClaudeAction.list) {
      sendList();
      return;
    }

    final window = claude.resolve(command.windowId);
    if (window == null) {
      client.send(const proto.HostError('No Claude window is open on the PC.'));
      sendList();
      return;
    }
    claude.focus(window);
    // Give the window a moment to take keyboard focus before typing into it.
    await Future<void>.delayed(const Duration(milliseconds: 120));
    if (!_clients.contains(client)) return;

    switch (command.action) {
      case proto.ClaudeAction.prompt:
      case proto.ClaudeAction.type:
        final text = command.text ?? '';
        if (text.length > _maxTextLength) {
          client.send(const proto.HostError('That is too much text at once.'));
          return;
        }
        if (text.isNotEmpty) input.typeText(text);
        if (command.action == proto.ClaudeAction.prompt) {
          input.claudeKey(proto.ClaudeAction.enter);
        }
      case proto.ClaudeAction.focus:
        break;
      default:
        input.claudeKey(command.action);
    }
    sendList();
  }

  /// A motion delta that is safe to hand to the input engine, or null if the
  /// frame should be ignored. Infinity and NaN would otherwise poison the
  /// sub-pixel accumulator for every movement after them.
  static double? _delta(double value) =>
      value.isFinite ? value.clamp(-_maxDelta, _maxDelta) : null;

  Future<void> _handleHello(ConnectedClient client, proto.Hello hello) async {
    client.helloTimer?.cancel();

    if (hello.version != proto.protocolVersion) {
      client.send(
        proto.HostError(
          'This phone speaks protocol v${hello.version}, '
          'but the host speaks v${proto.protocolVersion}. Update both apps.',
        ),
      );
      _dropClient(client, close: true);
      return;
    }

    final device = client.device;
    device
      ..name = _cleanLabel(hello.deviceName, device.name)
      ..platform = _cleanLabel(hello.platform, device.platform);

    // Each session ends with the phone holding a token nobody has used yet.
    final next = await store.rotateToken(
      device,
      presented: client.presentedToken,
      address: client.remoteAddress,
    );
    if (!_clients.contains(client)) return;

    client.ready = true;
    client.send(
      proto.Welcome(
        token: next,
        hostId: store.hostId,
        hostName: Platform.localHostname,
        hostVersion: hostVersion,
      ),
    );
    _sendState(client);
    log.info('connected', '${device.name} ${client.remoteAddress}');
    onClientConnected?.call(client);
    _notify();
  }

  /// Reports back, shortly after a click, whether focus landed somewhere the
  /// user can type — letting the phone raise its keyboard by itself.
  ///
  /// Only the most recent click matters, so a burst of rapid clicking results
  /// in one answer rather than a queue of stale ones.
  void _scheduleFocusCheck(ConnectedClient client) {
    if (!client.device.allows(Permission.keyboard)) return;
    client.focusTimer?.cancel();
    client.focusTimer = Timer(_focusSettleDelay, () async {
      final detector = _focus;
      if (detector == null) return;

      // Awaited, never blocking: the expensive half of this lives in another
      // isolate precisely so a window that will not answer cannot stall
      // cursor movement queued up behind it.
      final focused = await detector.isTextInputFocused();

      // The phone may well have gone away while we were waiting.
      if (!_clients.contains(client)) return;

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
        if (level != null && level.isFinite) controller.setLevel(level);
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
    virtualPad: gamepad.virtualAvailable,
  );

  bool _pointerVisible = false;

  void _sendState(ConnectedClient client) => client.send(currentState);

  void _broadcastState() {
    final state = currentState;
    for (final client in _clients) {
      if (client.ready) client.send(state);
    }
    _notify();
  }

  // -------------------------------------------------------------------------
  // Managing phones
  // -------------------------------------------------------------------------

  /// Ends a phone's session without forgetting it; it may reconnect.
  void disconnect(ConnectedClient client) => _dropClient(client, close: true);

  /// Ends every session at once.
  void disconnectAll() {
    for (final client in _clients.toList()) {
      _dropClient(client, close: true);
    }
  }

  /// Disconnects a phone and forgets its token.
  Future<void> revoke(PairedDevice device) async {
    for (final client in _clients.toList()) {
      if (client.device.id == device.id) _dropClient(client, close: true);
    }
    await store.forget(device.id);
    log.info('forgot phone', device.name);
    _notify();
  }

  /// Disconnects and forgets every phone.
  Future<void> revokeAll() async {
    disconnectAll();
    await store.forgetAll();
    log.info('forgot all phones');
    _notify();
  }

  Future<void> setPermission(
    PairedDevice device,
    Permission permission, {
    required bool allowed,
  }) async {
    await store.setPermission(device, permission, allowed: allowed);
    if (!allowed) input.releaseAll();
    _notify();
  }

  static String _randomToken(int bytes) => base64Url
      .encode(List<int>.generate(bytes, (_) => _random.nextInt(256)))
      .replaceAll('=', '');
}

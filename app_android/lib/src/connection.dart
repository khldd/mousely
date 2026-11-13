import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:mousely_protocol/mousely_protocol.dart' as proto;

import 'storage.dart';

enum LinkState {
  /// Nothing connected, nothing being attempted.
  idle,
  connecting,

  /// Was connected; trying to get back.
  reconnecting,
  connected,

  /// Stopped trying. [MouselyLink.failure] says why.
  failed,
}

/// Why the link gave up, which decides what the UI offers next.
enum LinkFailure {
  /// The PC no longer recognises this phone: forgotten, or unused for too long.
  revoked,

  /// Something answered at the PC's address with a different certificate.
  /// Either the PC was reinstalled, or someone is impersonating it.
  identityChanged,

  /// The PC speaks a different protocol version.
  versionMismatch,

  /// Could not reach the PC at all.
  unreachable,
}

/// How a pairing attempt ended.
enum PairOutcome {
  paired,

  /// The code or secret was wrong.
  wrongCode,

  /// The check digits did not match the certificate this phone saw: a typo,
  /// or a machine in the middle that is not the PC showing the code.
  mismatch,

  /// Pairing is not open on the PC.
  closed,

  /// Someone clicked Deny on the PC.
  denied,

  /// Too many wrong attempts; pairing closed on the PC.
  tooManyAttempts,

  /// The PC could not be reached.
  unreachable,

  /// The PC runs an incompatible version.
  versionMismatch,

  /// Cancelled from the phone.
  cancelled,
}

/// Progress while pairing, for the UI.
enum PairStage { idle, connecting, verifying, awaitingApproval }

/// SHA-256 of a DER certificate, as lowercase hex.
String certificateFingerprint(List<int> der) => sha256.convert(der).toString();

/// The phone's side of the control channel.
///
/// Owns pairing, the authenticated session, keep-alive, reconnection, and the
/// outbound coalescing that turns a burst of touch events into one frame.
///
/// Every connection is TLS and checked against the certificate fingerprint
/// pinned at pairing. A PC that cannot present that exact certificate never
/// sees this phone's token, whatever a discovery beacon claimed.
class MouselyLink extends ChangeNotifier {
  MouselyLink({required this.storage, required this.deviceName});

  final Storage storage;
  final String deviceName;

  WebSocket? _socket;
  StreamSubscription<dynamic>? _subscription;

  /// Bumped on every connect and teardown. Work that finishes after its
  /// generation has passed — a slow connect, a late timeout — is discarded
  /// rather than clobbering the connection that replaced it.
  int _generation = 0;

  LinkState _state = LinkState.idle;
  LinkState get state => _state;

  LinkFailure? failure;

  /// Human-readable detail for the current state.
  String? message;

  /// The PC this link is (or is trying to be) connected to.
  SavedHost? currentHost;

  proto.HostState hostState = const proto.HostState(
    volume: 0,
    muted: false,
    dndEnabled: false,
    pointerVisible: false,
  );

  /// Round-trip time, updated by keep-alive. Separate from [notifyListeners]
  /// so a ping does not rebuild every screen listening to the link.
  final ValueNotifier<int?> latencyMs = ValueNotifier(null);

  /// Pairing progress, for the pairing screens.
  final ValueNotifier<PairStage> pairStage = ValueNotifier(PairStage.idle);

  /// The Claude windows open on the PC, refreshed while the Claude tab is
  /// showing.
  final ValueNotifier<List<proto.ClaudeWindowInfo>> claudeWindows =
      ValueNotifier(const []);

  /// Raised when the PC reports that a click landed on (or left) a text field,
  /// so the UI can bring its keyboard up without a second tap.
  void Function(bool textFieldFocused)? onKeyboardHint;

  bool get connected => _state == LinkState.connected;

  static const _connectTimeout = Duration(seconds: 4);
  static const _welcomeTimeout = Duration(seconds: 5);

  // -------------------------------------------------------------------------
  // TLS
  // -------------------------------------------------------------------------

  /// A client that accepts exactly one certificate.
  static HttpClient _pinnedClient(String fingerprint) =>
      HttpClient(context: SecurityContext(withTrustedRoots: false))
        ..connectionTimeout = _connectTimeout
        ..badCertificateCallback = (cert, _, _) =>
            certificateFingerprint(cert.der) == fingerprint;

  // -------------------------------------------------------------------------
  // Pairing
  // -------------------------------------------------------------------------

  WebSocket? _pairSocket;
  bool _pairCancelled = false;

  /// Pairs using a scanned QR code. The code names the certificate to expect,
  /// so this is safe on any network.
  Future<PairOutcome> pairWithInvite(proto.PairingInvite invite) async {
    _pairCancelled = false;
    pairStage.value = PairStage.connecting;
    try {
      for (final address in invite.addresses) {
        if (_pairCancelled) return PairOutcome.cancelled;
        final WebSocket socket;
        try {
          socket = await WebSocket.connect(
            proto.hostUri(address, invite.port, proto.pairingPath).toString(),
            customClient: _pinnedClient(invite.fingerprint),
            compression: CompressionOptions.compressionOff,
          ).timeout(_connectTimeout);
        } on WebSocketException catch (e) {
          if (e.httpStatusCode == HttpStatus.notFound) {
            return PairOutcome.closed;
          }
          continue;
        } on Object {
          continue;
        }
        return await _runPairing(
          socket,
          address: address,
          port: invite.port,
          fingerprint: invite.fingerprint,
          request: proto.PairRequest(
            deviceName: deviceName,
            platform: 'android',
            deviceId: storage.deviceId,
            secret: invite.secret,
          ),
        );
      }
      return PairOutcome.unreachable;
    } finally {
      pairStage.value = PairStage.idle;
    }
  }

  /// Pairs by the ten-digit code shown on the PC, for when scanning is not
  /// possible.
  ///
  /// The phone has no fingerprint to pin yet, so it notes whichever
  /// certificate the other end presents and then checks the code's last four
  /// digits against it *before sending anything*. Only the PC that displayed
  /// the code can make those digits match.
  Future<PairOutcome> pairWithCode({
    required String address,
    required int port,
    required String code,
  }) async {
    _pairCancelled = false;
    pairStage.value = PairStage.connecting;
    try {
      String? seen;
      final client =
          HttpClient(context: SecurityContext(withTrustedRoots: false))
            ..connectionTimeout = _connectTimeout
            ..badCertificateCallback = (cert, _, _) {
              seen = certificateFingerprint(cert.der);
              return true;
            };

      final WebSocket socket;
      try {
        socket = await WebSocket.connect(
          proto.hostUri(address, port, proto.pairingPath).toString(),
          customClient: client,
          compression: CompressionOptions.compressionOff,
        ).timeout(_connectTimeout);
      } on WebSocketException catch (e) {
        return e.httpStatusCode == HttpStatus.notFound
            ? PairOutcome.closed
            : PairOutcome.unreachable;
      } on Object {
        return PairOutcome.unreachable;
      }

      pairStage.value = PairStage.verifying;
      final fingerprint = seen;
      final pin = fingerprint == null
          ? null
          : proto.PairingCode.verify(code, fingerprint);
      if (fingerprint == null || pin == null) {
        await socket.close();
        return PairOutcome.mismatch;
      }

      return await _runPairing(
        socket,
        address: address,
        port: port,
        fingerprint: fingerprint,
        request: proto.PairRequest(
          deviceName: deviceName,
          platform: 'android',
          deviceId: storage.deviceId,
          pin: pin,
        ),
      );
    } finally {
      pairStage.value = PairStage.idle;
    }
  }

  /// Gives up on a pairing in progress.
  void cancelPairing() {
    _pairCancelled = true;
    unawaited(_pairSocket?.close());
  }

  Future<PairOutcome> _runPairing(
    WebSocket socket, {
    required String address,
    required int port,
    required String fingerprint,
    required proto.PairRequest request,
  }) async {
    _pairSocket = socket;
    final outcome = Completer<PairOutcome>();
    proto.Welcome? welcome;
    void finish(PairOutcome value) {
      if (!outcome.isCompleted) outcome.complete(value);
    }

    // Everything here is synchronous on purpose: the PC sends its welcome and
    // closes straight away, and the close must not overtake the welcome.
    final subscription = socket.listen(
      (dynamic data) {
        if (data is! String) return;
        final proto.HostMessage message;
        try {
          message = proto.Codec.decodeHost(data);
        } on proto.ProtocolError {
          return;
        }
        switch (message) {
          case proto.PairPending():
            pairStage.value = PairStage.awaitingApproval;
          case proto.Welcome():
            if (message.token.isEmpty || message.hostId.isEmpty) {
              finish(PairOutcome.unreachable);
              return;
            }
            welcome = message;
            finish(PairOutcome.paired);
          case proto.PairFailed():
            finish(switch (message.reason) {
              proto.PairFailure.wrongPin => PairOutcome.wrongCode,
              proto.PairFailure.closed ||
              proto.PairFailure.expired => PairOutcome.closed,
              proto.PairFailure.denied ||
              proto.PairFailure.rejected => PairOutcome.denied,
              proto.PairFailure.tooManyAttempts => PairOutcome.tooManyAttempts,
            });
          case proto.HostError():
            finish(PairOutcome.versionMismatch);
          default:
            break;
        }
      },
      onDone: () =>
          finish(_pairCancelled ? PairOutcome.cancelled : PairOutcome.closed),
      onError: (Object _) => finish(PairOutcome.unreachable),
      cancelOnError: true,
    );

    socket.add(proto.Codec.encodeClient(request));

    try {
      // Long enough for the user to walk to the PC and click Allow.
      final result = await outcome.future.timeout(
        const Duration(minutes: 2),
        onTimeout: () => PairOutcome.closed,
      );
      final accepted = welcome;
      if (result == PairOutcome.paired && accepted != null) {
        final host = SavedHost(
          hostId: accepted.hostId,
          hostName: accepted.hostName,
          fingerprint: fingerprint,
          addresses: [address],
          port: port,
        );
        await storage.saveHost(host, token: accepted.token);
        unawaited(connectTo(host));
      }
      return result;
    } finally {
      await subscription.cancel();
      await socket.close();
      _pairSocket = null;
    }
  }

  // -------------------------------------------------------------------------
  // The control session
  // -------------------------------------------------------------------------

  Timer? _reconnectTimer;
  int _reconnectAttempts = 0;
  final _random = Random();

  /// The address a discovery beacon most recently placed [currentHost] at.
  String? _beaconAddress;

  /// Connects to a paired PC, trying each address it is known by.
  Future<void> connectTo(SavedHost host) async {
    await _teardown();
    currentHost = host;
    failure = null;
    _reconnectAttempts = 0;
    _beaconAddress = null;
    _setState(LinkState.connecting, 'Connecting to ${host.hostName}…');
    await _attempt();
  }

  Future<void> _attempt() async {
    final host = currentHost;
    if (host == null) return;
    final generation = ++_generation;

    final token = storage.tokenFor(host.hostId);
    if (token == null) {
      _fail(LinkFailure.revoked, 'Pair with ${host.hostName} again.');
      return;
    }

    final candidates = [
      ?_beaconAddress,
      ...host.addresses.where((a) => a != _beaconAddress),
    ];

    var sawWrongCertificate = false;
    var busy = false;
    var paused = false;

    for (final address in candidates) {
      if (generation != _generation) return;
      final WebSocket socket;
      try {
        socket = await WebSocket.connect(
          proto.hostUri(address, host.port, proto.controlPath).toString(),
          headers: {HttpHeaders.authorizationHeader: 'Bearer $token'},
          customClient: _pinnedClient(host.fingerprint),
          compression: CompressionOptions.compressionOff,
        ).timeout(_connectTimeout);
      } on HandshakeException {
        sawWrongCertificate = true;
        continue;
      } on TlsException {
        sawWrongCertificate = true;
        continue;
      } on WebSocketException catch (e) {
        switch (e.httpStatusCode) {
          case HttpStatus.unauthorized:
            if (generation != _generation) return;
            _fail(
              LinkFailure.revoked,
              '${host.hostName} no longer recognises this phone. '
              'Pair again to reconnect.',
            );
            return;
          case HttpStatus.conflict:
            busy = true;
          case HttpStatus.tooManyRequests:
            paused = true;
        }
        continue;
      } on Object {
        continue;
      }

      if (generation != _generation) {
        unawaited(socket.close());
        return;
      }
      if (await _startSession(socket, host, address, generation)) return;
      // The session did not get as far as a welcome; try the next address.
    }

    if (generation != _generation) return;

    if (sawWrongCertificate && !busy && !paused) {
      // Never send the token anywhere else, and do not keep knocking.
      _fail(
        LinkFailure.identityChanged,
        'Something at ${host.hostName}\'s address is not the PC you paired '
        'with. If you reinstalled Mousely Host, pair again.',
      );
      return;
    }

    _scheduleReconnect(
      busy
          ? 'Another phone is controlling ${host.hostName}.'
          : paused
          ? '${host.hostName} has paused Mousely.'
          : 'Cannot reach ${host.hostName}. Is it on and on this Wi-Fi?',
      slow: busy || paused,
    );
  }

  /// Sends hello and waits for the welcome. True once the session is live.
  Future<bool> _startSession(
    WebSocket socket,
    SavedHost host,
    String address,
    int generation,
  ) async {
    final welcome = Completer<proto.Welcome?>();

    _socket = socket;
    _subscription = socket.listen(
      (dynamic data) {
        if (data is! String) return;
        final proto.HostMessage message;
        try {
          message = proto.Codec.decodeHost(data);
        } on proto.ProtocolError {
          return;
        }
        if (message is proto.Welcome && !welcome.isCompleted) {
          welcome.complete(message);
          return;
        }
        if (message is proto.HostError && !welcome.isCompleted) {
          welcome.complete(null);
          if (message.message.contains('protocol')) {
            _fail(LinkFailure.versionMismatch, message.message);
          }
          return;
        }
        _onFrame(message);
      },
      onError: (Object _) => _onDropped(generation),
      onDone: () {
        if (!welcome.isCompleted) welcome.complete(null);
        _onDropped(generation);
      },
      cancelOnError: true,
    );

    socket.add(
      proto.Codec.encodeClient(
        proto.Hello(
          deviceName: deviceName,
          platform: 'android',
          deviceId: storage.deviceId,
        ),
      ),
    );

    final reply = await welcome.future.timeout(
      _welcomeTimeout,
      onTimeout: () => null,
    );
    if (generation != _generation) return true;
    if (reply == null) {
      if (_state == LinkState.failed) return true;
      await _closeSocket();
      return false;
    }

    // The PC issues a new token every session; the old one stays valid until
    // this one is used, so saving it can never lock the phone out.
    final updated = host.withName(reply.hostName).withAddress(address);
    currentHost = updated;
    await storage.saveHost(updated, token: reply.token);
    if (generation != _generation) return true;

    _reconnectAttempts = 0;
    _startKeepAlive(generation);
    _setState(LinkState.connected, updated.hostName);
    sendFeel();
    return true;
  }

  // -------------------------------------------------------------------------
  // Incoming frames
  // -------------------------------------------------------------------------

  void _onFrame(proto.HostMessage message) {
    switch (message) {
      case proto.HostState():
        hostState = message;
        notifyListeners();
      case proto.KeyboardHint():
        onKeyboardHint?.call(message.textFieldFocused);
      case proto.Pong():
        _onPong(message.seq);
      case proto.HostError():
        this.message = message.message;
        notifyListeners();
      case proto.ClaudeWindows():
        claudeWindows.value = message.windows;
      case proto.Welcome():
      case proto.PairPending():
      case proto.PairFailed():
        break;
    }
  }

  // -------------------------------------------------------------------------
  // Keep-alive
  // -------------------------------------------------------------------------

  /// A link that has gone quiet this long is treated as dead. Wi-Fi that drops
  /// out from under a phone leaves the socket looking open for minutes; this
  /// is what notices within a couple of seconds instead.
  static const _deadAfter = Duration(milliseconds: 3500);
  static const _pingEvery = Duration(seconds: 1);

  Timer? _pingTimer;
  int _pingSeq = 0;
  final Map<int, DateTime> _pingsInFlight = {};
  DateTime _lastHeard = DateTime.now();

  void _startKeepAlive(int generation) {
    _pingTimer?.cancel();
    _lastHeard = DateTime.now();
    _pingsInFlight.clear();
    _pingTimer = Timer.periodic(_pingEvery, (_) {
      if (generation != _generation) return;
      if (DateTime.now().difference(_lastHeard) > _deadAfter) {
        _onDropped(generation);
        return;
      }
      _ping();
    });
    _ping();
  }

  void _ping() {
    final seq = ++_pingSeq;
    _pingsInFlight[seq] = DateTime.now();
    // Only the last few are worth matching; older answers are noise.
    _pingsInFlight.removeWhere((k, _) => k < seq - 8);
    _send(proto.Ping(seq));
  }

  void _onPong(int seq) {
    _lastHeard = DateTime.now();
    final sent = _pingsInFlight.remove(seq);
    if (sent == null) return;
    final sample = DateTime.now().difference(sent).inMilliseconds;
    final previous = latencyMs.value;
    // Smoothed, so the readout does not flicker with every sample.
    latencyMs.value = previous == null
        ? sample
        : ((previous * 3 + sample) / 4).round();
  }

  /// Called when the app comes back to the foreground. Whatever the socket
  /// claims, the network may have changed while the screen was off.
  void onResume() {
    switch (_state) {
      case LinkState.connected:
        // Probe now, and let the dead-link check decide quickly.
        _lastHeard = DateTime.now().subtract(_deadAfter ~/ 2);
        _ping();
      case LinkState.reconnecting:
        _reconnectNow();
      case LinkState.idle:
      case LinkState.connecting:
      case LinkState.failed:
        break;
    }
  }

  /// Fed by discovery. A paired PC that turns up at a new address is followed
  /// there — safely, since its certificate is still checked.
  void onBeacon(proto.HostBeacon beacon) {
    final host = currentHost;
    if (host == null || beacon.hostId != host.hostId) return;
    if (beacon.port != host.port) return;
    final moved = _beaconAddress != beacon.address;
    _beaconAddress = beacon.address;
    if (moved && _state == LinkState.reconnecting) _reconnectNow();
  }

  // -------------------------------------------------------------------------
  // Dropping and reconnecting
  // -------------------------------------------------------------------------

  void _onDropped(int generation) {
    if (generation != _generation) return;
    if (_state == LinkState.failed || _state == LinkState.idle) return;
    final host = currentHost;
    _generation++;
    unawaited(_closeSocket());
    _resetMotion();
    _scheduleReconnect(
      host == null ? 'Connection lost' : 'Reconnecting to ${host.hostName}…',
    );
  }

  /// Exponential backoff with jitter, capped low: walking out of Wi-Fi range
  /// mid-talk should recover within seconds of walking back.
  void _scheduleReconnect(String reason, {bool slow = false}) {
    _reconnectTimer?.cancel();
    if (currentHost == null) return;
    _reconnectAttempts++;
    final base = slow ? 4000 : 300;
    final cap = slow ? 15000 : 4000;
    final exp = min(cap, base * pow(1.7, min(_reconnectAttempts - 1, 12)));
    final delay = Duration(
      milliseconds: (exp * (0.75 + _random.nextDouble() * 0.5)).round(),
    );
    _setState(LinkState.reconnecting, reason);
    _reconnectTimer = Timer(delay, () => unawaited(_attempt()));
  }

  void _reconnectNow() {
    _reconnectTimer?.cancel();
    _reconnectAttempts = 0;
    unawaited(_attempt());
  }

  /// Tries again after a failure, from the UI.
  Future<void> retry() async {
    final host = currentHost;
    if (host == null) return;
    await connectTo(storage.hostById(host.hostId) ?? host);
  }

  void _fail(LinkFailure reason, String text) {
    _generation++;
    _reconnectTimer?.cancel();
    _pingTimer?.cancel();
    unawaited(_closeSocket());
    failure = reason;
    latencyMs.value = null;
    _setState(LinkState.failed, text);
  }

  Future<void> disconnect() async {
    await _teardown();
    currentHost = null;
    failure = null;
    _setState(LinkState.idle, null);
  }

  Future<void> _teardown() async {
    _generation++;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _pingTimer?.cancel();
    _pingTimer = null;
    _resetMotion();
    latencyMs.value = null;
    await _closeSocket();
  }

  Future<void> _closeSocket() async {
    final subscription = _subscription;
    final socket = _socket;
    _subscription = null;
    _socket = null;
    await subscription?.cancel();
    try {
      await socket?.close();
    } on Object {
      // Already gone.
    }
  }

  // -------------------------------------------------------------------------
  // Outbound
  // -------------------------------------------------------------------------

  /// Touch events arrive from the engine in batches, one per display frame.
  /// Motion is summed across a batch and sent once, in a microtask that runs
  /// right after the batch: one frame per frame of input, with no timer adding
  /// latency on top.
  ///
  /// Each frame also says how long the finger took to cover that distance,
  /// measured from the touch events' own timestamps, so the PC accelerates by
  /// real finger speed rather than by how the phone happened to batch things.
  double _pendingDx = 0;
  double _pendingDy = 0;
  double _pendingScrollX = 0;
  double _pendingScrollY = 0;
  bool _flushScheduled = false;

  final _clock = Stopwatch()..start();

  /// Timestamp of the newest motion already sent, and of the newest pending.
  Duration? _motionSentAt;
  Duration? _motionLatestAt;
  Duration? _motionStartAt;

  /// After a pause this long, the next movement is timed as one fresh frame
  /// rather than as slow motion spread over the whole pause.
  static const _motionGap = Duration(milliseconds: 60);
  static const _oneFrame = Duration(microseconds: 8333);

  void _noteMotion(Duration? at) {
    final now = at ?? _clock.elapsed;
    if (_motionStartAt == null) {
      final previous = _motionSentAt;
      _motionStartAt =
          previous != null && now - previous <= _motionGap && now > previous
          ? previous
          : now - _oneFrame;
    }
    _motionLatestAt = now;
  }

  void _scheduleFlush() {
    if (_flushScheduled) return;
    _flushScheduled = true;
    scheduleMicrotask(flushMotion);
  }

  /// Sends any accumulated motion now.
  void flushMotion() {
    _flushScheduled = false;
    final start = _motionStartAt;
    final end = _motionLatestAt;
    Duration? interval;
    if (start != null && end != null) {
      interval = end - start;
      if (interval < const Duration(milliseconds: 1)) {
        interval = const Duration(milliseconds: 1);
      }
      _motionSentAt = end;
    }
    _motionStartAt = null;

    if (_pendingDx != 0 || _pendingDy != 0) {
      _sendMotion(proto.Codec.motionMove, _pendingDx, _pendingDy, interval);
      _pendingDx = 0;
      _pendingDy = 0;
    }
    if (_pendingScrollX != 0 || _pendingScrollY != 0) {
      _sendMotion(
        proto.Codec.motionScroll,
        _pendingScrollX,
        _pendingScrollY,
        interval,
      );
      _pendingScrollX = 0;
      _pendingScrollY = 0;
    }
  }

  /// Seven bytes per frame; anything larger than one frame can carry is split.
  void _sendMotion(int tag, double dx, double dy, Duration? interval) {
    const limit = proto.Codec.maxMotionPerFrame;
    final parts = max(1, (max(dx.abs(), dy.abs()) / limit).ceil());
    for (var i = 0; i < parts; i++) {
      _sendRaw(proto.Codec.encodeMotion(tag, dx / parts, dy / parts, interval));
    }
  }

  void _resetMotion() {
    _pendingDx = 0;
    _pendingDy = 0;
    _pendingScrollX = 0;
    _pendingScrollY = 0;
    _motionStartAt = null;
    _motionLatestAt = null;
    _motionSentAt = null;
  }

  /// Relative pointer motion. [at] is the touch event's timestamp.
  void move(double dx, double dy, {Duration? at}) {
    if (!connected || !dx.isFinite || !dy.isFinite) return;
    _noteMotion(at);
    _pendingDx += dx;
    _pendingDy += dy;
    _scheduleFlush();
  }

  void scroll(double dx, double dy, {Duration? at}) {
    if (!connected || !dx.isFinite || !dy.isFinite) return;
    _noteMotion(at);
    _pendingScrollX += dx;
    _pendingScrollY += dy;
    _scheduleFlush();
  }

  /// Anything that acts at the cursor goes out after the motion before it, so
  /// a click lands exactly where the finger stopped.
  void _sendDiscrete(proto.ClientMessage message) {
    if (!connected) return;
    flushMotion();
    _send(message);
  }

  void click(proto.MouseButton button, {int count = 1}) =>
      _sendDiscrete(proto.MouseClick(button, count: count));

  void setButton(proto.MouseButton button, {required bool pressed}) =>
      _sendDiscrete(proto.MouseButtonEvent(button, pressed: pressed));

  void slide(proto.SlideAction action) =>
      _sendDiscrete(proto.SlideCommand(action));

  void volume(proto.VolumeAction action, {double? level}) =>
      _sendDiscrete(proto.VolumeCommand(action, level: level));

  /// Volume slider drags produce a value per frame; the PC only needs a few a
  /// second, and the last value always gets through.
  Timer? _volumeTimer;
  double? _pendingVolume;
  double? _sentVolume;

  void setVolumeLevel(double level) {
    _pendingVolume = level.clamp(0.0, 1.0);
    if (_volumeTimer != null) return;
    _sendVolume();
    _volumeTimer = Timer.periodic(const Duration(milliseconds: 60), (timer) {
      if (_pendingVolume == _sentVolume) {
        timer.cancel();
        _volumeTimer = null;
        return;
      }
      _sendVolume();
    });
  }

  void _sendVolume() {
    final level = _pendingVolume;
    if (level == null) return;
    _sentVolume = level;
    volume(proto.VolumeAction.set, level: level);
  }

  void media(proto.MediaAction action) =>
      _sendDiscrete(proto.MediaCommand(action));

  void pointer({
    required bool visible,
    required proto.PointerStyle style,
    required double size,
  }) => _sendDiscrete(
    proto.PointerCommand(visible: visible, style: style, size: size),
  );

  void dnd({required bool enabled}) =>
      _sendDiscrete(proto.DndCommand(enabled: enabled));

  void typeText(String text) {
    // Long pastes go in chunks the host will accept.
    const chunk = 1500;
    for (var i = 0; i < text.length; i += chunk) {
      _sendDiscrete(
        proto.TypeText(text.substring(i, min(text.length, i + chunk))),
      );
    }
  }

  void key(proto.SpecialKey key) => _sendDiscrete(proto.KeyPress(key));

  /// The gamepad. Only changes are sent; the gamepad screen keeps calling
  /// this every frame while a stick or trigger is held, which re-sends the
  /// state so the PC knows the phone is still there.
  proto.GamepadState _lastPad = const proto.GamepadState();

  void gamepad(proto.GamepadState state, {bool force = false}) {
    if (!connected) return;
    if (!force && state == _lastPad) return;
    _lastPad = state;
    _sendRaw(proto.Codec.encodeGamepad(state));
  }

  void remote(proto.RemoteAction action) =>
      _sendDiscrete(proto.RemoteCommand(action));

  void claude(proto.ClaudeAction action, {String? windowId, String? text}) {
    if (text != null && text.length > 1500) {
      // The PC accepts long prompts in pieces; type the rest, then send.
      for (var i = 0; i < text.length; i += 1500) {
        final last = i + 1500 >= text.length;
        _sendDiscrete(
          proto.ClaudeCommand(
            last ? action : proto.ClaudeAction.type,
            windowId: windowId,
            text: text.substring(i, last ? text.length : i + 1500),
          ),
        );
      }
      return;
    }
    _sendDiscrete(proto.ClaudeCommand(action, windowId: windowId, text: text));
  }

  void gesture(proto.GestureAction action) =>
      _sendDiscrete(proto.GestureCommand(action));

  /// Pinch zoom. Small steps are summed and sent with the motion of the same
  /// frame, so a pinch is not a flood of tiny messages.
  double _pendingZoom = 0;

  void zoom(double notches) {
    if (!connected || !notches.isFinite) return;
    _pendingZoom += notches;
    if (_pendingZoom.abs() < 0.05) return;
    final amount = _pendingZoom;
    _pendingZoom = 0;
    _send(proto.ZoomCommand(amount));
  }

  /// Tells the PC how the pointer should feel. Sent at the start of every
  /// session and whenever the settings change.
  void sendFeel() {
    if (!connected) return;
    _send(storage.settings.feel);
  }

  void _send(proto.ClientMessage message) =>
      _sendRaw(proto.Codec.encodeClient(message));

  void _sendRaw(Object frame) {
    final socket = _socket;
    if (socket == null) return;
    try {
      socket.add(frame);
      framesSent++;
    } on Object {
      _onDropped(_generation);
    }
  }

  /// Frames sent since the link was created, for diagnostics.
  int framesSent = 0;

  void _setState(LinkState state, String? message) {
    _state = state;
    this.message = message;
    notifyListeners();
  }

  @override
  void dispose() {
    _volumeTimer?.cancel();
    unawaited(_teardown());
    latencyMs.dispose();
    claudeWindows.dispose();
    pairStage.dispose();
    super.dispose();
  }
}

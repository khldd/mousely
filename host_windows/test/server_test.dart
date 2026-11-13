import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mousely_host/src/audit_log.dart';
import 'package:mousely_host/src/input_engine.dart';
import 'package:mousely_host/src/notification_controller.dart';
import 'package:mousely_host/src/pairing_store.dart';
import 'package:mousely_host/src/server.dart';
import 'package:mousely_host/src/tls_identity.dart';
import 'package:mousely_protocol/mousely_protocol.dart' as proto;

/// Drives a real [MouselyServer] over real TLS WebSockets, the same way the
/// phone does — and the same way someone who is *not* the phone would.
void main() {
  late Directory temp;
  late MouselyServer server;
  late InputEngine input;
  late TlsIdentity identity;
  late int port;

  // Generating a key is the slow part; one identity serves every test.
  setUpAll(() => identity = TlsIdentity.generate());

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('mousely_server_test');
    final store = await PairingStore.loadFrom(
      File('${temp.path}${Platform.pathSeparator}store.json'),
    );

    // A port well away from a host the developer may have running.
    port = await _freePort();
    store.settings.port = port;
    await store.save();

    input = InputEngine();
    server = MouselyServer(
      store: store,
      input: input,
      notifications: NotificationController(),
      identity: identity,
      log: AuditLog.memory(),
      bindOverride: [InternetAddress.loopbackIPv4],
    );
    await server.start();
  });

  tearDown(() async {
    await server.stop();
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  /// An HTTP client that trusts exactly [fingerprint], like a paired phone.
  HttpClient pinned([String? fingerprint]) =>
      HttpClient(context: SecurityContext(withTrustedRoots: false))
        ..badCertificateCallback = (cert, _, _) =>
            TlsIdentity.fingerprintOfDer(cert.der) ==
            (fingerprint ?? identity.fingerprint);

  Future<(WebSocket, _Frames)> open(
    String path, {
    Map<String, dynamic>? headers,
  }) async {
    final socket = await WebSocket.connect(
      'wss://127.0.0.1:$port$path',
      headers: headers,
      customClient: pinned(),
      compression: CompressionOptions.compressionOff,
    );
    addTearDown(socket.close);
    return (socket, _Frames(socket));
  }

  /// The HTTP status a WebSocket upgrade is refused with, read straight off
  /// the response rather than out of an error message.
  Future<int> refusal(String path, {Map<String, dynamic>? headers}) async {
    final client = pinned();
    try {
      final request = await client.getUrl(
        Uri.parse('https://127.0.0.1:$port$path'),
      );
      request.headers
        ..set('Connection', 'Upgrade')
        ..set('Upgrade', 'websocket')
        ..set('Sec-WebSocket-Version', '13')
        ..set('Sec-WebSocket-Key', 'dGhlIHNhbXBsZSBub25jZQ==');
      headers?.forEach((k, v) => request.headers.set(k, v as Object));
      final response = await request.close();
      final status = response.statusCode;
      if (status != HttpStatus.switchingProtocols) await response.drain<void>();
      return status;
    } finally {
      client.close(force: true);
    }
  }

  const phone = proto.PairRequest(
    deviceName: 'Test phone',
    platform: 'android',
    deviceId: 'device-0001',
  );

  /// Pairs through the QR path and returns the issued token.
  Future<String> pairByQr({String deviceId = 'device-0001'}) async {
    final window = server.openPairing();
    final (socket, frames) = await open(proto.pairingPath);
    socket.add(
      proto.Codec.encodeClient(
        proto.PairRequest(
          deviceName: 'Test phone',
          platform: 'android',
          deviceId: deviceId,
          secret: window.secret,
        ),
      ),
    );
    final welcome = await frames.next as proto.Welcome;
    return welcome.token;
  }

  /// Opens an authenticated control session and completes the hello.
  Future<(WebSocket, _Frames, String)> control(String token) async {
    final (socket, frames) = await open(
      proto.controlPath,
      headers: {'Authorization': 'Bearer $token'},
    );
    socket.add(
      proto.Codec.encodeClient(
        const proto.Hello(
          deviceName: 'Test phone',
          platform: 'android',
          deviceId: 'device-0001',
        ),
      ),
    );
    final welcome = await frames.next as proto.Welcome;
    expect(await frames.next, isA<proto.HostState>());
    return (socket, frames, welcome.token);
  }

  group('transport', () {
    test('the server listens only where it was told to', () {
      expect(server.running, isTrue);
      expect(server.lastError, isNull);
      expect(server.localAddresses, ['127.0.0.1']);
    });

    test('plain, unencrypted connections get nowhere', () async {
      await expectLater(
        WebSocket.connect(
          'ws://127.0.0.1:$port${proto.controlPath}',
        ).timeout(const Duration(seconds: 5)),
        throwsA(anything),
      );
    });

    test(
      'a phone pinned to a different certificate will not connect',
      () async {
        final impostor = TlsIdentity.generate();
        await expectLater(
          WebSocket.connect(
            'wss://127.0.0.1:$port${proto.controlPath}',
            customClient: pinned(impostor.fingerprint),
          ),
          throwsA(isA<HandshakeException>()),
        );
      },
    );
  });

  group('strangers', () {
    test('the control channel does not upgrade without a token', () async {
      expect(await refusal(proto.controlPath), HttpStatus.unauthorized);
      expect(
        await refusal(
          proto.controlPath,
          headers: {'Authorization': 'Bearer definitely-not-a-real-token'},
        ),
        HttpStatus.unauthorized,
      );
      expect(server.clients, isEmpty);
    });

    test('pairing does not exist until it is opened on the PC', () async {
      expect(await refusal(proto.pairingPath), HttpStatus.notFound);
    });

    test('requests from a web page are refused outright', () async {
      final token = await pairByQr();
      expect(
        await refusal(
          proto.controlPath,
          headers: {
            'Authorization': 'Bearer $token',
            'Origin': 'https://evil.example',
          },
        ),
        HttpStatus.forbidden,
      );
    });

    test('unknown paths reveal nothing about the app', () async {
      final client = pinned();
      addTearDown(client.close);
      final request = await client.getUrl(
        Uri.parse('https://127.0.0.1:$port/'),
      );
      final response = await request.close();
      final body = await response
          .transform(const SystemEncoding().decoder)
          .join();
      expect(response.statusCode, HttpStatus.notFound);
      expect(body, isEmpty);
    });

    test('repeated refusals get an address ignored for a while', () async {
      for (var i = 0; i < 5; i++) {
        expect(await refusal(proto.controlPath), HttpStatus.unauthorized);
      }
      expect(await refusal(proto.controlPath), HttpStatus.tooManyRequests);
    });
  });

  group('pairing', () {
    test('the QR secret pairs a phone, which is then remembered', () async {
      final token = await pairByQr();
      expect(token, isNotEmpty);
      expect(server.store.devices.single.name, 'Test phone');
      expect(server.pairing, isNull, reason: 'the window closes on success');

      final (_, _, next) = await control(token);
      expect(next, isNot(token), reason: 'each session issues a fresh token');
      expect(server.clients.single.deviceName, 'Test phone');
    });

    test('a wrong secret burns one of the shared attempts', () async {
      final window = server.openPairing();
      final (socket, frames) = await open(proto.pairingPath);
      socket.add(
        proto.Codec.encodeClient(
          const proto.PairRequest(
            deviceName: 'Impostor',
            platform: 'android',
            deviceId: 'device-9999',
            secret: 'not-the-secret-at-all',
          ),
        ),
      );
      final failure = await frames.next as proto.PairFailed;
      expect(failure.reason, proto.PairFailure.wrongPin);
      expect(failure.attemptsLeft, MouselyServer.pairingAttempts - 1);
      expect(window.attemptsLeft, MouselyServer.pairingAttempts - 1);
      expect(server.store.devices, isEmpty);
    });

    test('opening new connections does not buy more guesses', () async {
      server.openPairing();
      var wrong = 0;
      // Each guess arrives on its own fresh connection.
      for (var i = 0; i < MouselyServer.pairingAttempts; i++) {
        final (socket, frames) = await open(proto.pairingPath);
        socket.add(
          proto.Codec.encodeClient(
            proto.PairRequest(
              deviceName: 'Guesser',
              platform: 'android',
              deviceId: 'device-9999',
              pin: '00000$i',
            ),
          ),
        );
        final reply = await frames.next;
        await socket.close();
        if (reply is proto.PairFailed &&
            reply.reason == proto.PairFailure.wrongPin) {
          wrong++;
        }
      }
      expect(wrong, MouselyServer.pairingAttempts);
      expect(server.pairing, isNull, reason: 'the window shuts for everyone');
      expect(await refusal(proto.pairingPath), isNot(101));
      expect(server.store.devices, isEmpty);
    });

    test('the typed code needs a click on the PC before it pairs', () async {
      final window = server.openPairing();
      expect(window.code, hasLength(proto.PairingCode.length));
      expect(
        proto.PairingCode.verify(window.code, identity.fingerprint),
        window.pin,
        reason: 'the phone can check the code against the certificate',
      );

      final (socket, frames) = await open(proto.pairingPath);
      socket.add(
        proto.Codec.encodeClient(
          proto.PairRequest(
            deviceName: phone.deviceName,
            platform: phone.platform,
            deviceId: phone.deviceId,
            pin: window.pin,
          ),
        ),
      );

      expect(await frames.next, isA<proto.PairPending>());
      expect(server.store.devices, isEmpty, reason: 'not until approved');
      expect(server.pairing!.pending!.deviceName, 'Test phone');

      await server.approvePairing();
      expect(await frames.next, isA<proto.Welcome>());
      expect(server.store.devices.single.name, 'Test phone');
    });

    test('denying on the PC pairs nothing and closes the window', () async {
      final window = server.openPairing();
      final (socket, frames) = await open(proto.pairingPath);
      socket.add(
        proto.Codec.encodeClient(
          proto.PairRequest(
            deviceName: phone.deviceName,
            platform: phone.platform,
            deviceId: phone.deviceId,
            pin: window.pin,
          ),
        ),
      );
      await frames.next;

      server.denyPairing();
      final failure = await frames.next as proto.PairFailed;
      expect(failure.reason, proto.PairFailure.denied);
      expect(server.store.devices, isEmpty);
      expect(server.pairing, isNull);
    });

    test('pairing the same phone again replaces it', () async {
      final first = await pairByQr();
      final second = await pairByQr();
      expect(server.store.devices, hasLength(1));
      expect(server.store.deviceForToken(first), isNull);
      expect(server.store.deviceForToken(second), isNotNull);
    });

    test(
      'device names cannot smuggle control characters onto the screen',
      () async {
        final window = server.openPairing();
        final (socket, frames) = await open(proto.pairingPath);
        socket.add(
          proto.Codec.encodeClient(
            proto.PairRequest(
              deviceName: 'Nice\u202Ephone\n${'x' * 200}',
              platform: 'android',
              deviceId: 'device-0002',
              secret: window.secret,
            ),
          ),
        );
        await frames.next;
        final name = server.store.devices.single.name;
        expect(name.length, lessThanOrEqualTo(40));
        expect(name, isNot(contains('\n')));
        expect(name, isNot(contains('\u202E')));
      },
    );
  });

  group('tokens', () {
    test('the previous token still works until the new one is used', () async {
      final first = await pairByQr();
      final (socket, _, second) = await control(first);
      await socket.close();

      // The phone never saw the reply: it comes back with the old token.
      final (socket2, _, third) = await control(first);
      await socket2.close();
      expect(third, isNot(second));

      // Once it uses the newest token, the oldest stops working.
      final (socket3, _, _) = await control(third);
      await socket3.close();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(
        await refusal(
          proto.controlPath,
          headers: {'Authorization': 'Bearer $first'},
        ),
        HttpStatus.unauthorized,
      );
    });

    test('forgetting a phone ends its session and its token', () async {
      final token = await pairByQr();
      final (socket, _, next) = await control(token);
      final closed = socket.done;

      await server.revoke(server.store.devices.single);
      await closed.timeout(const Duration(seconds: 5));

      expect(server.clients, isEmpty);
      expect(
        await refusal(
          proto.controlPath,
          headers: {'Authorization': 'Bearer $next'},
        ),
        HttpStatus.unauthorized,
      );
    });

    test('a pairing unused for too long lapses', () async {
      final token = await pairByQr();
      server.store.devices.single.lastSeen = DateTime.now().subtract(
        const Duration(days: 91),
      );
      expect(
        await refusal(
          proto.controlPath,
          headers: {'Authorization': 'Bearer $token'},
        ),
        HttpStatus.unauthorized,
      );
    });
  });

  group('sessions', () {
    test('ping is answered with the matching pong', () async {
      final (socket, frames, _) = await control(await pairByQr());
      socket.add(proto.Codec.encodeClient(const proto.Ping(4242)));
      final pong = await frames.next as proto.Pong;
      expect(pong.seq, 4242);
    });

    test('nothing is acted on before the hello', () async {
      final token = await pairByQr();
      final (socket, _) = await open(
        proto.controlPath,
        headers: {'Authorization': 'Bearer $token'},
      );
      socket.add(
        proto.Codec.encodeClient(
          const proto.MouseButtonEvent(proto.MouseButton.left, pressed: true),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(input.heldButtons, isEmpty);
      expect(server.clients, isEmpty);
    });

    test(
      'malformed frames are answered, then the session is cut off',
      () async {
        final (socket, frames, _) = await control(await pairByQr());

        socket.add('this is not a protocol frame');
        expect(await frames.next, isA<proto.HostError>());

        socket.add('{"t":"mv","x":"sideways"}');
        expect(await frames.next, isA<proto.HostError>());
        expect(server.running, isTrue);

        for (var i = 0; i < 12; i++) {
          socket.add('{"t":"nonsense"}');
        }
        await socket.done.timeout(const Duration(seconds: 5));
        expect(server.clients, isEmpty);
      },
    );

    test(
      'non-finite motion is ignored rather than poisoning the cursor',
      () async {
        final (socket, frames, _) = await control(await pairByQr());
        socket.add('{"t":"mv","x":1e999,"y":0}');
        socket.add('{"t":"scr","x":0,"y":-1e999}');
        socket.add(proto.Codec.encodeClient(const proto.Ping(1)));
        expect(await frames.next, isA<proto.Pong>());
      },
    );

    test('binary motion frames are understood', () async {
      final (socket, frames, _) = await control(await pairByQr());
      socket.add(
        proto.Codec.encodeMotion(
          proto.Codec.motionMove,
          0,
          0,
          const Duration(milliseconds: 8),
        ),
      );
      socket.add([9, 9, 9]);
      // The short frame is rejected; the valid one was not.
      expect(await frames.next, isA<proto.HostError>());
      socket.add(proto.Codec.encodeClient(const proto.Ping(2)));
      expect(await frames.next, isA<proto.Pong>());
    });

    test('feel settings from the phone reach the engine, clamped', () async {
      final (socket, frames, _) = await control(await pairByQr());
      socket.add(
        proto.Codec.encodeClient(
          const proto.FeelSettings(
            acceleration: 99,
            scrollSpeed: 1.5,
            naturalScrolling: false,
          ),
        ),
      );
      socket.add(proto.Codec.encodeClient(const proto.Ping(3)));
      await frames.next;
      expect(input.acceleration, 1.2);
      expect(input.scrollSpeed, 1.5);
      expect(input.naturalScrolling, isFalse);
    });

    test(
      'the Claude remote lists windows and never acts without a target',
      () async {
        final (socket, frames, _) = await control(await pairByQr());
        socket.add(
          proto.Codec.encodeClient(
            const proto.ClaudeCommand(proto.ClaudeAction.list),
          ),
        );
        expect(await frames.next, isA<proto.ClaudeWindows>());

        // A window id the host never handed out is refused, not acted on.
        socket.add(
          proto.Codec.encodeClient(
            const proto.ClaudeCommand(
              proto.ClaudeAction.approve,
              windowId: '987654321',
            ),
          ),
        );
        expect(await frames.next, isA<proto.HostError>());
      },
    );

    test('the gamepad needs the pointer permission', () async {
      final token = await pairByQr();
      await server.setPermission(
        server.store.devices.single,
        Permission.pointer,
        allowed: false,
      );
      final (socket, frames, _) = await control(token);
      socket.add(
        proto.Codec.encodeGamepad(
          const proto.GamepadState(buttons: proto.GamepadState.a),
        ),
      );
      socket.add(proto.Codec.encodeClient(const proto.Ping(9)));
      expect(await frames.next, isA<proto.Pong>());
      expect(input.heldButtons, isEmpty);
    });

    test('oversized text is refused', () async {
      final (socket, frames, _) = await control(await pairByQr());
      socket.add(proto.Codec.encodeClient(proto.TypeText('a' * 2001)));
      expect(await frames.next, isA<proto.HostError>());
    });

    test('a permission switched off on the PC is enforced', () async {
      final token = await pairByQr();
      final device = server.store.devices.single;
      await server.setPermission(device, Permission.pointer, allowed: false);

      final (socket, frames, _) = await control(token);
      socket.add(
        proto.Codec.encodeClient(
          const proto.MouseButtonEvent(proto.MouseButton.left, pressed: true),
        ),
      );
      socket.add(proto.Codec.encodeClient(const proto.Ping(1)));
      await frames.next;
      expect(input.heldButtons, isEmpty);
    });

    test('a dropped connection releases any held mouse button', () async {
      final (socket, frames, _) = await control(await pairByQr());

      socket.add(
        proto.Codec.encodeClient(
          const proto.MouseButtonEvent(proto.MouseButton.left, pressed: true),
        ),
      );
      socket.add(proto.Codec.encodeClient(const proto.Ping(1)));
      await frames.next;
      expect(input.heldButtons, contains(proto.MouseButton.left));

      await socket.close();
      await Future<void>.delayed(const Duration(milliseconds: 250));

      expect(
        input.heldButtons,
        isEmpty,
        reason: 'losing Wi-Fi mid-drag must not leave the button stuck down',
      );
    });

    test('forgetting a phone mid-drag releases the button too', () async {
      final (socket, frames, _) = await control(await pairByQr());
      socket.add(
        proto.Codec.encodeClient(
          const proto.MouseButtonEvent(proto.MouseButton.left, pressed: true),
        ),
      );
      socket.add(proto.Codec.encodeClient(const proto.Ping(1)));
      await frames.next;

      await server.revoke(server.store.devices.single);
      expect(input.heldButtons, isEmpty);
    });

    test('a second phone cannot take over while one is in control', () async {
      final a = await pairByQr();
      final b = await pairByQr(deviceId: 'device-0002');
      await control(a);
      expect(
        await refusal(
          proto.controlPath,
          headers: {'Authorization': 'Bearer $b'},
        ),
        HttpStatus.conflict,
      );
    });

    test('the same phone reconnecting replaces its old session', () async {
      final token = await pairByQr();
      final (first, _, next) = await control(token);
      await control(next);
      await first.done.timeout(const Duration(seconds: 5));
      expect(server.clients, hasLength(1));
    });

    test(
      'the on-screen pointer comes down when the last phone leaves',
      () async {
        final shown = <bool>[];
        server.onPointerChanged = (visible, _, _) => shown.add(visible);

        final (socket, frames, _) = await control(await pairByQr());
        socket.add(
          proto.Codec.encodeClient(const proto.PointerCommand(visible: true)),
        );
        await frames.next;
        await socket.close();
        await Future<void>.delayed(const Duration(milliseconds: 250));

        expect(shown, [true, false]);
      },
    );
  });

  group('pausing', () {
    test('a paused host drops everyone and stops listening', () async {
      final (socket, _, next) = await control(await pairByQr());

      await server.setPaused(true);
      await socket.done.timeout(const Duration(seconds: 5));
      expect(server.running, isFalse);
      await expectLater(
        WebSocket.connect(
          'wss://127.0.0.1:$port${proto.controlPath}',
          headers: {'Authorization': 'Bearer $next'},
          customClient: pinned(),
        ).timeout(const Duration(seconds: 5)),
        throwsA(anything),
      );

      await server.setPaused(false);
      expect(server.running, isTrue);
    });
  });

  test('the log records refusals but never what was typed', () async {
    await refusal(proto.controlPath);
    final (socket, frames, _) = await control(await pairByQr());
    socket.add(proto.Codec.encodeClient(const proto.TypeText('hunter2')));
    socket.add(proto.Codec.encodeClient(const proto.Ping(1)));
    await frames.next;

    final lines = server.log.entries.map((e) => e.toString()).join('\n');
    expect(lines, contains('refused connection'));
    expect(lines, contains('paired'));
    expect(lines, isNot(contains('hunter2')));
  });
}

/// Pull-based access to decoded host frames.
class _Frames {
  _Frames(WebSocket socket) {
    socket.listen(
      (dynamic data) {
        if (data is! String) return;
        final message = proto.Codec.decodeHost(data);
        if (_waiting.isNotEmpty) {
          _waiting.removeAt(0).complete(message);
        } else {
          _buffered.add(message);
        }
      },
      onError: (Object _) {},
      cancelOnError: false,
    );
  }

  final _buffered = <proto.HostMessage>[];
  final _waiting = <Completer<proto.HostMessage>>[];

  Future<proto.HostMessage> get next {
    if (_buffered.isNotEmpty) return Future.value(_buffered.removeAt(0));
    final completer = Completer<proto.HostMessage>();
    _waiting.add(completer);
    return completer.future.timeout(const Duration(seconds: 5));
  }
}

/// A port nothing is listening on right now.
Future<int> _freePort() async {
  final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = probe.port;
  await probe.close();
  return port;
}

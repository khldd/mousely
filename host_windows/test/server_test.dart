import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mousely_host/src/input_engine.dart';
import 'package:mousely_host/src/notification_controller.dart';
import 'package:mousely_host/src/pairing_store.dart';
import 'package:mousely_host/src/server.dart';
import 'package:mousely_protocol/mousely_protocol.dart' as proto;

/// Drives a real [MouselyServer] over a real WebSocket, the same way the phone
/// does. Running in-process means the test can read the pairing PIN straight
/// off the server rather than off the screen, so the success path — the one
/// that actually matters — is covered rather than only the rejection path.
void main() {
  late Directory temp;
  late MouselyServer server;
  late InputEngine input;
  late int port;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('mousely_server_test');
    final store = await PairingStore.loadFrom(
      File('${temp.path}${Platform.pathSeparator}store.json'),
    );

    // A port well away from a host the developer may have running.
    port = 47690 + DateTime.now().millisecond % 40;
    store.settings.port = port;
    await store.save();

    input = InputEngine();
    server = MouselyServer(
      store: store,
      input: input,
      notifications: NotificationController(),
    );
    await server.start();
  });

  tearDown(() async {
    await server.stop();
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  Future<(WebSocket, _Frames)> connect() async {
    final socket = await WebSocket.connect('ws://127.0.0.1:$port/ws');
    return (socket, _Frames(socket));
  }

  test('the server listens and advertises itself', () {
    expect(server.running, isTrue);
    expect(server.lastError, isNull);
    expect(server.port, port);
  });

  test('an unpaired phone is challenged, then pairs and is remembered',
      () async {
    final (socket, frames) = await connect();
    addTearDown(socket.close);

    socket.add(proto.Codec.encodeClient(
      const proto.Hello(deviceName: 'Test phone', platform: 'android'),
    ));

    expect(await frames.next, isA<proto.PairRequired>());

    // The PIN is only ever shown on the PC; read it from the server directly.
    final pending = server.pendingPairings.single;
    expect(pending.deviceName, 'Test phone');
    final pin = pending.pairing!.pin;
    expect(pin, matches(RegExp(r'^\d{6}$')));

    socket.add(proto.Codec.encodeClient(proto.PairRequest(
      pin: pin,
      deviceName: 'Test phone',
      platform: 'android',
    )));

    final welcome = await frames.next;
    expect(welcome, isA<proto.Welcome>());
    final token = (welcome as proto.Welcome).token;
    expect(token, isNotEmpty);

    // The PC now knows this phone.
    expect(server.store.devices.single.name, 'Test phone');

    // And the token alone gets it back in, with no second PIN.
    final (socket2, frames2) = await connect();
    addTearDown(socket2.close);
    socket2.add(proto.Codec.encodeClient(proto.Hello(
      deviceName: 'Test phone',
      platform: 'android',
      token: token,
    )));
    expect(await frames2.next, isA<proto.Welcome>());
  });

  test('a wrong PIN is refused and burns an attempt', () async {
    final (socket, frames) = await connect();
    addTearDown(socket.close);

    socket.add(proto.Codec.encodeClient(
      const proto.Hello(deviceName: 'Test phone', platform: 'android'),
    ));
    await frames.next;

    socket.add(proto.Codec.encodeClient(const proto.PairRequest(
      pin: '000000',
      deviceName: 'Test phone',
      platform: 'android',
    )));

    final failure = await frames.next;
    expect(failure, isA<proto.PairFailed>());
    expect((failure as proto.PairFailed).reason, proto.PairFailure.wrongPin);
    expect(failure.attemptsLeft, 4);
    expect(server.store.devices, isEmpty);
  });

  test('an unknown token falls back to a PIN rather than being let in',
      () async {
    final (socket, frames) = await connect();
    addTearDown(socket.close);

    socket.add(proto.Codec.encodeClient(const proto.Hello(
      deviceName: 'Impostor',
      platform: 'android',
      token: 'definitely-not-a-real-token',
    )));

    expect(await frames.next, isA<proto.PairRequired>());
  });

  test('commands are refused until the connection is authenticated', () async {
    final (socket, frames) = await connect();
    addTearDown(socket.close);

    socket.add(proto.Codec.encodeClient(const proto.Hello(
      deviceName: 'Impostor',
      platform: 'android',
    )));
    await frames.next;

    socket.add(proto.Codec.encodeClient(const proto.MouseMove(400, 400)));

    final response = await frames.next;
    expect(response, isA<proto.HostError>());
    expect((response as proto.HostError).message, contains('not paired'));
  });

  test('a malformed frame is answered with an error, not a crash', () async {
    final (socket, frames) = await connect();
    addTearDown(socket.close);

    socket.add('this is not a protocol frame');

    expect(await frames.next, isA<proto.HostError>());
    expect(server.running, isTrue);
  });

  test('ping is answered with the matching pong', () async {
    final (socket, frames) = await connect();
    addTearDown(socket.close);

    final token = await _pair(socket, frames, server);
    expect(token, isNotEmpty);

    socket.add(proto.Codec.encodeClient(const proto.Ping(4242)));

    // Skip the state push that follows a successful pairing.
    var message = await frames.next;
    if (message is proto.HostState) message = await frames.next;

    expect(message, isA<proto.Pong>());
    expect((message as proto.Pong).seq, 4242);
  });

  // Whether SendInput actually shifts the cursor is covered in
  // input_engine_test.dart, where no server or socket sits in between.

  test('a dropped connection releases any held mouse button', () async {
    final (socket, frames) = await connect();
    await _pair(socket, frames, server);

    socket.add(proto.Codec.encodeClient(
      const proto.MouseButtonEvent(proto.MouseButton.left, pressed: true),
    ));
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(input.heldButtons, contains(proto.MouseButton.left));

    await socket.close();
    await Future<void>.delayed(const Duration(milliseconds: 250));

    expect(
      input.heldButtons,
      isEmpty,
      reason: 'losing Wi-Fi mid-drag must not leave the button stuck down',
    );
  });
}

/// Completes a pairing and returns the issued token.
Future<String> _pair(
  WebSocket socket,
  _Frames frames,
  MouselyServer server,
) async {
  socket.add(proto.Codec.encodeClient(
    const proto.Hello(deviceName: 'Test phone', platform: 'android'),
  ));
  await frames.next;

  final pin = server.pendingPairings.single.pairing!.pin;
  socket.add(proto.Codec.encodeClient(proto.PairRequest(
    pin: pin,
    deviceName: 'Test phone',
    platform: 'android',
  )));

  final welcome = await frames.next as proto.Welcome;
  return welcome.token;
}

/// Pull-based access to decoded host frames.
class _Frames {
  _Frames(WebSocket socket) {
    socket.listen((dynamic data) {
      if (data is! String) return;
      final message = proto.Codec.decodeHost(data);
      if (_waiting.isNotEmpty) {
        _waiting.removeAt(0).complete(message);
      } else {
        _buffered.add(message);
      }
    }, onError: (Object _) {}, cancelOnError: false);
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

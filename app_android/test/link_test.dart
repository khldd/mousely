import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mousely/src/connection.dart';
import 'package:mousely/src/storage.dart';
import 'package:mousely_host/src/audit_log.dart';
import 'package:mousely_host/src/input_engine.dart';
import 'package:mousely_host/src/notification_controller.dart';
import 'package:mousely_host/src/pairing_store.dart';
import 'package:mousely_host/src/server.dart';
import 'package:mousely_host/src/tls_identity.dart';
import 'package:mousely_protocol/mousely_protocol.dart' as proto;
import 'package:shared_preferences/shared_preferences.dart';

/// The phone's real link against the real host, end to end over TLS on
/// loopback. These are the flows a person actually goes through.
void main() {
  late Directory temp;
  late MouselyServer server;
  late InputEngine input;
  late int port;
  late MemorySecretStore secrets;
  late Storage storage;
  late MouselyLink link;

  late TlsIdentity identity;
  setUpAll(() => identity = TlsIdentity.generate());

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('mousely_link_test');
    final store = await PairingStore.loadFrom(
      File('${temp.path}${Platform.pathSeparator}store.json'),
    );
    port = await _freePort();
    store.settings.port = port;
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

    SharedPreferences.setMockInitialValues({});
    secrets = MemorySecretStore();
    storage = await Storage.load(secrets: secrets);
    link = MouselyLink(storage: storage, deviceName: 'Test phone');
  });

  tearDown(() async {
    await link.disconnect();
    await server.stop();
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  /// Waits until [check] holds, polling the event loop.
  Future<void> until(bool Function() check, {int ms = 5000}) async {
    final deadline = DateTime.now().add(Duration(milliseconds: ms));
    while (!check()) {
      if (DateTime.now().isAfter(deadline)) {
        fail('condition not met; link is ${link.state}: ${link.message}');
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  proto.PairingInvite inviteFor(PairingWindow window, {String? fingerprint}) =>
      proto.PairingInvite(
        hostId: server.store.hostId,
        hostName: 'Test PC',
        addresses: const ['127.0.0.1'],
        port: port,
        fingerprint: fingerprint ?? identity.fingerprint,
        secret: window.secret,
      );

  test('scanning the QR code pairs and connects', () async {
    final window = server.openPairing();
    expect(await link.pairWithInvite(inviteFor(window)), PairOutcome.paired);

    await until(() => link.connected);
    expect(server.clients.single.deviceName, 'Test phone');

    final saved = storage.hosts.single;
    expect(saved.fingerprint, identity.fingerprint);
    expect(
      secrets.values.values.single,
      isNotEmpty,
      reason: 'the token lives in the secret store',
    );
  });

  test('the token rotates and the next launch reconnects with it', () async {
    final window = server.openPairing();
    await link.pairWithInvite(inviteFor(window));
    await until(() => link.connected);
    final first = storage.tokenFor(server.store.hostId);

    await link.disconnect();
    final relaunched = MouselyLink(storage: storage, deviceName: 'Test phone');
    addTearDown(relaunched.disconnect);
    await relaunched.connectTo(storage.hosts.single);
    await until(() => relaunched.connected);
    expect(storage.tokenFor(server.store.hostId), isNot(first));
  });

  test('a QR code naming another certificate never pairs', () async {
    final window = server.openPairing();
    final impostor = TlsIdentity.generate();
    final outcome = await link.pairWithInvite(
      inviteFor(window, fingerprint: impostor.fingerprint),
    );
    expect(outcome, PairOutcome.unreachable);
    expect(server.store.devices, isEmpty);
  });

  test('the typed code pairs once the PC clicks Allow', () async {
    final window = server.openPairing();
    final pairing = link.pairWithCode(
      address: '127.0.0.1',
      port: port,
      code: window.code,
    );
    // The phone hears it a moment after the PC records it.
    await until(() => server.pairing?.pending != null);
    await until(() => link.pairStage.value == PairStage.awaitingApproval);

    await server.approvePairing();
    expect(await pairing, PairOutcome.paired);
    await until(() => link.connected);
  });

  test('a code whose check digits do not match the certificate is refused '
      'without sending anything', () async {
    final window = server.openPairing();
    // Right PIN, check digits for some other machine.
    final forged = proto.PairingCode.compose(window.pin, 'ab' * 32);
    final outcome = await link.pairWithCode(
      address: '127.0.0.1',
      port: port,
      code: forged,
    );
    expect(outcome, PairOutcome.mismatch);
    expect(
      window.attemptsLeft,
      MouselyServer.pairingAttempts,
      reason: 'the PC never even saw a guess',
    );
  });

  test('a wrong code reports it', () async {
    final window = server.openPairing();
    final wrongPin = window.pin == '000000' ? '111111' : '000000';
    final outcome = await link.pairWithCode(
      address: '127.0.0.1',
      port: port,
      code: proto.PairingCode.compose(wrongPin, identity.fingerprint),
    );
    expect(outcome, PairOutcome.wrongCode);
  });

  test('pairing is refused while closed on the PC', () async {
    final outcome = await link.pairWithCode(
      address: '127.0.0.1',
      port: port,
      code: '0000000000',
    );
    expect(outcome, PairOutcome.closed);
  });

  test('a forgotten phone is told so and stops retrying', () async {
    final window = server.openPairing();
    await link.pairWithInvite(inviteFor(window));
    await until(() => link.connected);

    await server.revoke(server.store.devices.single);
    await until(() => link.state == LinkState.failed);
    expect(link.failure, LinkFailure.revoked);
  });

  test('a PC that changed identity gets no token', () async {
    final window = server.openPairing();
    await link.pairWithInvite(inviteFor(window));
    await until(() => link.connected);
    await link.disconnect();

    // Same address and port, different certificate: an impostor.
    await server.stop();
    final impostor = MouselyServer(
      store: server.store,
      input: input,
      notifications: NotificationController(),
      identity: TlsIdentity.generate(),
      log: AuditLog.memory(),
      bindOverride: [InternetAddress.loopbackIPv4],
    );
    await impostor.start();
    addTearDown(impostor.stop);

    await link.connectTo(storage.hosts.single);
    await until(() => link.state == LinkState.failed);
    expect(link.failure, LinkFailure.identityChanged);
    expect(impostor.log.entries.where((e) => e.event == 'connected'), isEmpty);
  });

  test('a dropped session reconnects by itself', () async {
    final window = server.openPairing();
    await link.pairWithInvite(inviteFor(window));
    await until(() => link.connected);

    server.disconnectAll();
    await until(() => link.state == LinkState.reconnecting);
    await until(() => link.connected);
  });

  test('pausing the PC holds the phone off until resumed', () async {
    final window = server.openPairing();
    await link.pairWithInvite(inviteFor(window));
    await until(() => link.connected);

    await server.setPaused(true);
    await until(() => link.state == LinkState.reconnecting);
    await server.setPaused(false);
    link.onResume();
    await until(() => link.connected, ms: 20000);
  });

  test('a click lands after the motion queued before it', () async {
    final window = server.openPairing();
    await link.pairWithInvite(inviteFor(window));
    await until(() => link.connected);

    link.move(3, 4);
    link.setButton(proto.MouseButton.left, pressed: true);
    await until(() => input.heldButtons.contains(proto.MouseButton.left));
    link.setButton(proto.MouseButton.left, pressed: false);
    await until(() => input.heldButtons.isEmpty);
  });

  test('motion goes out as one timed binary frame per batch', () async {
    final window = server.openPairing();
    await link.pairWithInvite(inviteFor(window));
    await until(() => link.connected);
    await until(() => server.clients.isNotEmpty);

    final before = link.framesSent;
    // Three touch samples in one engine batch, 4 ms apart.
    link.move(1, 0, at: const Duration(milliseconds: 100));
    link.move(1, 0, at: const Duration(milliseconds: 104));
    link.move(1, 0, at: const Duration(milliseconds: 108));
    await Future<void>.delayed(Duration.zero);
    expect(link.framesSent - before, 1, reason: 'coalesced into one frame');
  });

  test('motion is ignored while not connected', () async {
    link.move(10, 10);
    link.click(proto.MouseButton.left);
    expect(link.state, LinkState.idle);
  });

  test('latency is measured', () async {
    final window = server.openPairing();
    await link.pairWithInvite(inviteFor(window));
    await until(() => link.connected);
    await until(() => link.latencyMs.value != null);
    expect(link.latencyMs.value, lessThan(500));
  });
}

/// A port nothing is listening on right now.
Future<int> _freePort() async {
  final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = probe.port;
  await probe.close();
  return port;
}

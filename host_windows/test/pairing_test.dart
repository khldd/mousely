import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mousely_host/src/pairing_store.dart';

/// Covers the parts of pairing that decide whether a stranger on the network
/// can drive the PC. These run without the Windows shell, so they verify the
/// security-relevant logic independently of the desktop build.
void main() {
  late Directory temp;
  late File file;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('mousely_test');
    file = File('${temp.path}${Platform.pathSeparator}store.json');
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('a fresh store has an identity and no devices', () async {
    final store = await PairingStore.loadFrom(file);

    expect(store.hostId, isNotEmpty);
    expect(store.devices, isEmpty);
    expect(await file.exists(), isTrue);
  });

  test('identity and pairings survive a restart', () async {
    final first = await PairingStore.loadFrom(file);
    final token = await first.pairDevice(
      id: 'device-1',
      name: 'Pixel 8',
      platform: 'android',
    );

    final second = await PairingStore.loadFrom(file);

    expect(second.hostId, first.hostId);
    expect(second.devices.single.name, 'Pixel 8');
    expect(second.deviceForToken(token), isNotNull);
  });

  test('a valid token identifies its device', () async {
    final store = await PairingStore.loadFrom(file);
    final token = await store.pairDevice(
      id: 'device-1',
      name: 'Pixel 8',
      platform: 'android',
    );

    expect(store.deviceForToken(token)?.name, 'Pixel 8');
  });

  test('an unknown token is rejected', () async {
    final store = await PairingStore.loadFrom(file);
    await store.pairDevice(id: 'd', name: 'Pixel 8', platform: 'android');

    expect(store.deviceForToken('not-a-real-token'), isNull);
    expect(store.deviceForToken(''), isNull);
  });

  test('the raw token is never written to disk', () async {
    final store = await PairingStore.loadFrom(file);
    final token = await store.pairDevice(
      id: 'device-1',
      name: 'Pixel 8',
      platform: 'android',
    );

    // Only the digest should be persisted, so a leaked config file cannot be
    // replayed to take control of the PC.
    expect(await file.readAsString(), isNot(contains(token)));
    expect(
      await file.readAsString(),
      contains(PairingStore.hashToken(token)),
    );
  });

  test('tokens are distinct across devices', () async {
    final store = await PairingStore.loadFrom(file);
    final a = await store.pairDevice(id: 'a', name: 'A', platform: 'android');
    final b = await store.pairDevice(id: 'b', name: 'B', platform: 'android');

    expect(a, isNot(b));
    expect(store.deviceForToken(a)?.name, 'A');
    expect(store.deviceForToken(b)?.name, 'B');
  });

  test('re-pairing the same device replaces its old token', () async {
    final store = await PairingStore.loadFrom(file);
    final old = await store.pairDevice(
      id: 'device-1',
      name: 'Pixel 8',
      platform: 'android',
    );
    final fresh = await store.pairDevice(
      id: 'device-1',
      name: 'Pixel 8',
      platform: 'android',
    );

    expect(store.devices, hasLength(1));
    expect(store.deviceForToken(old), isNull);
    expect(store.deviceForToken(fresh), isNotNull);
  });

  test('forgetting a device revokes its token immediately', () async {
    final store = await PairingStore.loadFrom(file);
    final token = await store.pairDevice(
      id: 'device-1',
      name: 'Pixel 8',
      platform: 'android',
    );

    await store.forget('device-1');

    expect(store.deviceForToken(token), isNull);
    expect(store.devices, isEmpty);
  });

  test('a corrupt store starts fresh instead of refusing to launch', () async {
    await file.writeAsString('{ this is not json');

    final store = await PairingStore.loadFrom(file);

    expect(store.hostId, isNotEmpty);
    expect(store.devices, isEmpty);
  });

  test('settings round-trip', () async {
    final first = await PairingStore.loadFrom(file);
    first.settings.sensitivity = 2.4;
    first.settings.naturalScrolling = false;
    first.settings.port = 50000;
    await first.save();

    final second = await PairingStore.loadFrom(file);

    expect(second.settings.sensitivity, 2.4);
    expect(second.settings.naturalScrolling, isFalse);
    expect(second.settings.port, 50000);
  });
}

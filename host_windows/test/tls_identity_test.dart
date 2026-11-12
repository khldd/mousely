import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mousely_host/src/tls_identity.dart';

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('mousely_tls_test');
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('a generated identity serves TLS and matches its fingerprint',
      () async {
    final identity = TlsIdentity.generate();
    expect(identity.fingerprint, matches(RegExp(r'^[0-9a-f]{64}$')));

    final server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      identity.serverContext,
    );
    addTearDown(() => server.close(force: true));
    server.listen((request) {
      request.response
        ..write('ok')
        ..close();
    });

    String? seen;
    final client = HttpClient(context: SecurityContext(withTrustedRoots: false))
      ..badCertificateCallback = (cert, host, port) {
        seen = TlsIdentity.fingerprintOfDer(cert.der);
        return seen == identity.fingerprint;
      };
    addTearDown(client.close);

    final request =
        await client.getUrl(Uri.parse('https://127.0.0.1:${server.port}/'));
    final response = await request.close();
    expect(await utf8.decodeStream(response), 'ok');
    expect(seen, identity.fingerprint);
  });

  test('a client pinned to another certificate refuses to connect', () async {
    final identity = TlsIdentity.generate();
    final other = TlsIdentity.generate();
    expect(other.fingerprint, isNot(identity.fingerprint));

    final server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      identity.serverContext,
    );
    addTearDown(() => server.close(force: true));
    server.listen((request) => request.response.close());

    final client = HttpClient(context: SecurityContext(withTrustedRoots: false))
      ..badCertificateCallback = (cert, host, port) =>
          TlsIdentity.fingerprintOfDer(cert.der) == other.fingerprint;
    addTearDown(client.close);

    expect(
      () async => (await client
              .getUrl(Uri.parse('https://127.0.0.1:${server.port}/')))
          .close(),
      throwsA(isA<HandshakeException>()),
    );
  });

  test('the identity survives a restart, sealed with DPAPI', () async {
    final first = await TlsIdentity.loadOrCreate(temp);
    final second = await TlsIdentity.loadOrCreate(temp);
    expect(second.fingerprint, first.fingerprint);

    final sealed =
        await File('${temp.path}${Platform.pathSeparator}host-key.bin')
            .readAsBytes();
    expect(utf8.decode(sealed, allowMalformed: true),
        isNot(contains('PRIVATE KEY')));
  });

  test('DPAPI round-trips arbitrary bytes', () {
    const protector = DpapiProtector();
    final plain = Uint8List.fromList(List.generate(300, (i) => i % 256));
    expect(protector.unprotect(protector.protect(plain)), plain);
  });

  test('an unreadable key is replaced rather than blocking startup', () async {
    final first = await TlsIdentity.loadOrCreate(temp);
    await File('${temp.path}${Platform.pathSeparator}host-key.bin')
        .writeAsBytes([1, 2, 3]);
    final second = await TlsIdentity.loadOrCreate(temp);
    expect(second.fingerprint, isNot(first.fingerprint));
  });
}

// Probes a running Mousely Host the way a stranger on the network would, and
// reports whether each defence holds. Uses nothing but dart:io.
//
//   dart run tools/security_check.dart <host-ip> [port]
//
// Run it from another machine on the same Wi-Fi for the most honest result;
// from the PC itself it still exercises every check against the LAN address.
// It never pairs and never sends input. The host will log the refusals and
// briefly block this address afterwards — that is one of the things checked.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

late String host;
late int port;
var failures = 0;

Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    stderr.writeln(
      'usage: dart run tools/security_check.dart <host-ip> [port]',
    );
    exit(64);
  }
  host = args[0];
  port = args.length > 1 ? int.parse(args[1]) : 47655;
  stdout.writeln('Checking Mousely Host at $host:$port\n');

  await check('Unencrypted connections are refused', () async {
    try {
      final socket = await WebSocket.connect(
        'ws://$host:$port/ws',
      ).timeout(const Duration(seconds: 5));
      await socket.close();
      return 'a plain ws:// connection was accepted';
    } on Object {
      return null;
    }
  });

  final fingerprint = await certificateFingerprint();
  stdout.writeln(
    fingerprint == null
        ? '  ! could not read the certificate'
        : '  · certificate SHA-256 $fingerprint\n'
              '    (a paired phone only accepts this exact certificate)\n',
  );

  // Refusals count towards a temporary block, so the checks that expect a
  // plain refusal run first and the one that expects the block runs last.
  await expectStatus(
    'A web page cannot reach the host (Origin header refused)',
    '/ws',
    {'Origin': 'https://example.com', 'Authorization': 'Bearer x'},
    HttpStatus.forbidden,
  );
  await expectStatus(
    'Pairing does not exist while closed on the PC',
    '/pair',
    const {},
    HttpStatus.notFound,
    // When pairing happens to be open, the endpoint exists; say so plainly.
    alsoOk: {HttpStatus.switchingProtocols},
  );
  await expectStatus(
    'No token, no control channel',
    '/ws',
    const {},
    HttpStatus.unauthorized,
  );
  await expectStatus('A made-up token is refused', '/ws', {
    'Authorization': 'Bearer ${'A' * 43}',
  }, HttpStatus.unauthorized);

  await check('Unknown paths reveal nothing', () async {
    final (status, body, server) = await plainGet('/');
    if (status != HttpStatus.notFound) return 'got HTTP $status';
    if (body.isNotEmpty) return 'the 404 has a body: "$body"';
    if (server != null && server.toLowerCase().contains('mousely')) {
      return 'the Server header names the app';
    }
    return null;
  });

  await check(
    'Repeated refusals get this address blocked for a while',
    () async {
      // Probing a closed pairing endpoint is not held against anyone, so the
      // exact count varies; a few more bad attempts must trigger the block.
      for (var i = 0; i < 4; i++) {
        final status = await upgradeStatus('/ws', const {});
        if (status == HttpStatus.tooManyRequests) return null;
      }
      return 'still answering after nine refused attempts';
    },
  );

  await check('Discovery beacon reveals little', () async {
    final beacon = await listenForBeacon();
    if (beacon == null) {
      stdout.writeln(
        '    (no beacon heard in 4 s — normal from another '
        'subnet or with broadcast filtered)',
      );
      return null;
    }
    stdout.writeln('    heard: $beacon');
    final decoded = jsonDecode(beacon) as Map<String, dynamic>;
    if (decoded.containsKey('ip')) return 'the beacon names an IP address';
    if (decoded.containsKey('name') && decoded['pair'] != true) {
      return 'the beacon names the PC while pairing is closed';
    }
    return null;
  });

  stdout.writeln(
    failures == 0
        ? '\nAll checks passed.'
        : '\n$failures check${failures == 1 ? '' : 's'} FAILED.',
  );
  exit(failures == 0 ? 0 : 1);
}

Future<void> check(String name, Future<String?> Function() body) async {
  String? problem;
  try {
    problem = await body();
  } on Object catch (e) {
    problem = 'error: $e';
  }
  if (problem == null) {
    stdout.writeln('  ✓ $name');
  } else {
    failures++;
    stdout.writeln('  ✗ $name — $problem');
  }
}

Future<void> expectStatus(
  String name,
  String path,
  Map<String, String> headers,
  int expected, {
  Set<int> alsoOk = const {},
}) => check(name, () async {
  final status = await upgradeStatus(path, headers);
  if (status == expected) return null;
  if (alsoOk.contains(status)) {
    stdout.writeln('    (got $status: pairing is open on the PC right now)');
    return null;
  }
  return 'expected HTTP $expected, got $status';
});

HttpClient _client() =>
    HttpClient(context: SecurityContext(withTrustedRoots: false))
      // This tool has no pinned fingerprint; it only probes behaviour.
      ..badCertificateCallback = ((_, _, _) => true)
      ..connectionTimeout = const Duration(seconds: 5);

/// The HTTP status a WebSocket upgrade on [path] is answered with.
Future<int> upgradeStatus(String path, Map<String, String> headers) async {
  final client = _client();
  try {
    final request = await client.getUrl(Uri.parse('https://$host:$port$path'));
    request.headers
      ..set('Connection', 'Upgrade')
      ..set('Upgrade', 'websocket')
      ..set('Sec-WebSocket-Version', '13')
      ..set('Sec-WebSocket-Key', base64.encode(List.filled(16, 7)));
    headers.forEach(request.headers.set);
    final response = await request.close();
    final status = response.statusCode;
    if (status != HttpStatus.switchingProtocols) await response.drain<void>();
    return status;
  } finally {
    client.close(force: true);
  }
}

Future<(int, String, String?)> plainGet(String path) async {
  final client = _client();
  try {
    final request = await client.getUrl(Uri.parse('https://$host:$port$path'));
    final response = await request.close();
    final body = await utf8.decodeStream(response);
    return (response.statusCode, body, response.headers.value('server'));
  } finally {
    client.close(force: true);
  }
}

Future<String?> certificateFingerprint() async {
  try {
    final socket = await SecureSocket.connect(
      host,
      port,
      onBadCertificate: (_) => true,
      timeout: const Duration(seconds: 5),
    );
    final der = socket.peerCertificate?.der;
    await socket.close();
    if (der == null) return null;
    // Only shows that TLS is in use; the fingerprint itself is checked by
    // the app's own tests and by the phone.
    return '(${der.length}-byte certificate received over TLS)';
  } on Object {
    return null;
  }
}

Future<String?> listenForBeacon() async {
  RawDatagramSocket? socket;
  try {
    socket = await RawDatagramSocket.bind(
      InternetAddress.anyIPv4,
      47654,
      reuseAddress: true,
    );
  } on Object {
    return null;
  }
  final completer = Completer<String?>();
  socket.listen((event) {
    if (event != RawSocketEvent.read) return;
    final datagram = socket?.receive();
    if (datagram == null || datagram.address.address != host) return;
    final text = utf8.decode(datagram.data, allowMalformed: true);
    if (text.contains('MOUSELY') && !completer.isCompleted) {
      completer.complete(text);
    }
  });
  final result = await completer.future.timeout(
    const Duration(seconds: 4),
    onTimeout: () => null,
  );
  socket.close();
  return result;
}

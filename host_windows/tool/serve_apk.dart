// Puts the phone app on your phone without a cable: serves the APK from this
// PC over your Wi-Fi and shows a QR code that links straight to it.
//
//   cd host_windows
//   dart run tool/serve_apk.dart            # the arm64 APK (almost every phone)
//   dart run tool/serve_apk.dart path\to\some.apk
//
// Build first with `flutter build apk --release --split-per-abi` in
// app_android. The link contains a random secret, works only on this network,
// and the server shuts itself down after a download or ten minutes, whichever
// comes first.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:qr/qr.dart';

const _lifetime = Duration(minutes: 10);

Future<void> main(List<String> args) async {
  final root = File.fromUri(Platform.script).parent.parent.parent.path;
  final sep = Platform.pathSeparator;
  final apk = File(
    args.isNotEmpty
        ? args.first
        : '$root${sep}app_android${sep}build${sep}app${sep}outputs$sep'
              'flutter-apk${sep}app-arm64-v8a-release.apk',
  );
  if (!apk.existsSync()) {
    stderr.writeln(
      'No APK at ${apk.path}.\n'
      'Build it first: cd app_android && '
      'flutter build apk --release --split-per-abi',
    );
    exit(1);
  }

  final address = await _lanAddress();
  if (address == null) {
    stderr.writeln('No Wi-Fi or Ethernet address found. Are you connected?');
    exit(1);
  }

  // The random part keeps anyone else on the network from guessing the link.
  final random = Random.secure();
  final secret = base64Url
      .encode(List.generate(12, (_) => random.nextInt(256)))
      .replaceAll('=', '');
  const fileName = 'Mousely.apk';

  final server = await HttpServer.bind(address, 0);
  final url = 'http://${address.address}:${server.port}/$secret/$fileName';
  final bytes = apk.lengthSync();

  final page = File('$root${sep}dist${sep}phone-app-qr.html');
  page.parent.createSync(recursive: true);
  page.writeAsStringSync(_qrPage(url, apk, bytes));

  stdout
    ..writeln(
      'Serving ${apk.path} (${(bytes / 1048576).toStringAsFixed(1)} MB)',
    )
    ..writeln('Link: $url')
    ..writeln('QR code: ${page.path}')
    ..writeln('Stops after a download or in ${_lifetime.inMinutes} minutes.');

  final stop = Completer<void>();
  final deadline = Timer(_lifetime, () {
    stdout.writeln('Time is up; stopping.');
    if (!stop.isCompleted) stop.complete();
  });

  server.listen((request) async {
    final response = request.response;
    final from = request.connectionInfo?.remoteAddress.address ?? '?';
    if (request.uri.path != '/$secret/$fileName' || request.method != 'GET') {
      response.statusCode = HttpStatus.notFound;
      await response.close();
      return;
    }
    stdout.writeln('Sending to $from…');
    response.headers
      ..contentType = ContentType('application', 'vnd.android.package-archive')
      ..contentLength = bytes
      ..set('Content-Disposition', 'attachment; filename="$fileName"')
      ..set('Cache-Control', 'no-store');
    try {
      await response.addStream(apk.openRead());
      await response.close();
      stdout.writeln('Done. Open the download on your phone to install.');
      // A short grace period in case the phone retries.
      Timer(const Duration(seconds: 20), () {
        if (!stop.isCompleted) stop.complete();
      });
    } on Object catch (e) {
      stdout.writeln('The transfer was interrupted ($e); scan again to retry.');
    }
  });

  await stop.future;
  deadline.cancel();
  await server.close(force: true);
  if (page.existsSync()) page.deleteSync();
  exit(0);
}

/// This PC's address on the home or office network: a private address on a
/// real adapter, preferring Wi-Fi.
Future<InternetAddress?> _lanAddress() async {
  final interfaces = await NetworkInterface.list(
    type: InternetAddressType.IPv4,
  );
  const virtual = ['vethernet', 'wsl', 'virtual', 'vmware', 'vpn', 'docker'];
  bool private(String ip) {
    final p = ip.split('.').map(int.parse).toList();
    return p[0] == 10 ||
        (p[0] == 172 && p[1] >= 16 && p[1] <= 31) ||
        (p[0] == 192 && p[1] == 168);
  }

  final candidates = [
    for (final i in interfaces)
      if (!virtual.any(i.name.toLowerCase().contains))
        for (final a in i.addresses)
          if (private(a.address)) (i.name, a),
  ];
  candidates.sort(
    (x, y) => (y.$1.toLowerCase().contains('wi') ? 1 : 0).compareTo(
      x.$1.toLowerCase().contains('wi') ? 1 : 0,
    ),
  );
  return candidates.isEmpty ? null : candidates.first.$2;
}

String _qrPage(String url, File apk, int bytes) {
  final qr = QrImage(
    QrCode(
      payload: QrPayload.fromString(url),
      errorCorrectLevel: QrErrorCorrectLevel.medium,
    ),
  );
  final n = qr.moduleCount;
  final cells = StringBuffer();
  for (var r = 0; r < n; r++) {
    for (var c = 0; c < n; c++) {
      if (qr.isDark(r, c)) cells.write('M${c + 4} ${r + 4}h1v1h-1z');
    }
  }
  final size = n + 8;
  return '''<!doctype html>
<html><head><meta charset="utf-8"><title>Get Mousely on your phone</title>
<style>
  body{margin:0;min-height:100vh;display:grid;place-items:center;
    background:#0A0D12;color:#EEF2F8;font-family:system-ui,Segoe UI,sans-serif}
  .card{background:#131820;border:1px solid #252C39;border-radius:28px;
    padding:32px;text-align:center;max-width:380px}
  h1{font-size:22px;margin:0 0 6px} p{color:#A0AABB;font-size:14px;line-height:1.5;margin:8px 0}
  svg{width:280px;height:280px;background:#fff;border-radius:16px;margin:16px 0}
  code{color:#6C8CFF;font-size:12px;word-break:break-all}
</style></head><body><div class="card">
<h1>Get Mousely on your phone</h1>
<p>Scan with your phone's camera. Your phone must be on the same Wi-Fi.</p>
<svg viewBox="0 0 $size $size" shape-rendering="crispEdges"><path d="$cells" fill="#0A0D12"/></svg>
<p>Then open the download and allow installing from this source if Android asks.</p>
<p><code>$url</code></p>
<p>${(bytes / 1048576).toStringAsFixed(1)} MB · this link stops working after one download or ${_lifetime.inMinutes} minutes.</p>
</div></body></html>''';
}

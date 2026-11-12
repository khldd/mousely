import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Everything a phone needs to pair, carried by the QR code the host shows.
///
/// The code is read off the PC's own screen, so it is a channel an attacker on
/// the Wi-Fi cannot tamper with. It carries the host's certificate fingerprint
/// (so the phone knows exactly which machine it must be talking to) and a
/// one-time secret far too long to guess.
class PairingInvite {
  const PairingInvite({
    required this.hostId,
    required this.hostName,
    required this.addresses,
    required this.port,
    required this.fingerprint,
    required this.secret,
  });

  final String hostId;
  final String hostName;

  /// Every address the host is listening on; the phone tries each in turn.
  final List<String> addresses;
  final int port;

  /// Lowercase hex SHA-256 of the host certificate.
  final String fingerprint;

  /// One-time pairing secret, valid only while the pairing window is open.
  final String secret;

  static const _scheme = 'mousely';

  String encode() => Uri(
        scheme: _scheme,
        host: 'pair',
        queryParameters: {
          'v': '2',
          'id': hostId,
          'n': hostName,
          'a': addresses.join(','),
          'p': '$port',
          'fp': fingerprint,
          's': secret,
        },
      ).toString();

  /// Returns null for anything that is not a well-formed Mousely invite, so
  /// pointing the camera at an unrelated QR code is simply ignored.
  static PairingInvite? tryParse(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || uri.scheme != _scheme || uri.host != 'pair') return null;

    final q = uri.queryParameters;
    if (q['v'] != '2') return null;

    final id = q['id'];
    final fingerprint = q['fp']?.toLowerCase();
    final secret = q['s'];
    final port = int.tryParse(q['p'] ?? '');
    final addresses = (q['a'] ?? '')
        .split(',')
        .where((a) => _ipv4.hasMatch(a))
        .toList();

    if (id == null || id.isEmpty || id.length > 64) return null;
    if (fingerprint == null || !_sha256Hex.hasMatch(fingerprint)) return null;
    if (secret == null || secret.length < 16 || secret.length > 128) {
      return null;
    }
    if (port == null || port < 1 || port > 65535) return null;
    if (addresses.isEmpty || addresses.length > 8) return null;

    final name = q['n'] ?? '';
    return PairingInvite(
      hostId: id,
      hostName: name.isEmpty
          ? 'PC'
          : name.substring(0, name.length > 64 ? 64 : name.length),
      addresses: addresses,
      port: port,
      fingerprint: fingerprint,
      secret: secret,
    );
  }

  static final _ipv4 = RegExp(r'^\d{1,3}(\.\d{1,3}){3}$');
  static final _sha256Hex = RegExp(r'^[0-9a-f]{64}$');
}

/// The typed fallback for phones that cannot scan: ten digits shown on the PC.
///
/// The first six are a one-time PIN. The last four are derived from the PIN
/// *and* the host's certificate, and the phone checks them against the
/// certificate it is actually connected to before it sends anything. Someone
/// sitting in the middle of the connection presents a different certificate,
/// cannot know the PIN in advance, and so fails that check nine thousand nine
/// hundred and ninety-nine times in ten thousand — visibly, on the phone.
abstract final class PairingCode {
  static const pinLength = 6;
  static const checkLength = 4;
  static const length = pinLength + checkLength;

  static String checkDigits(String pin, String fingerprint) {
    final mac = Hmac(sha256, utf8.encode(pin))
        .convert(utf8.encode(fingerprint.toLowerCase()))
        .bytes;
    final value =
        ((mac[0] << 24) | (mac[1] << 16) | (mac[2] << 8) | mac[3]) & 0x7fffffff;
    return (value % 10000).toString().padLeft(checkLength, '0');
  }

  /// The full code the PC displays for [pin].
  static String compose(String pin, String fingerprint) =>
      '$pin${checkDigits(pin, fingerprint)}';

  /// The PIN half of [code] if its check digits match [fingerprint], the
  /// certificate the phone is really talking to. Null means the code was
  /// mistyped or the machine on the other end is not the one showing it.
  static String? verify(String code, String fingerprint) {
    final digits = code.replaceAll(RegExp(r'\D'), '');
    if (digits.length != length) return null;
    final pin = digits.substring(0, pinLength);
    final expected = checkDigits(pin, fingerprint);
    return constantTimeEquals(digits.substring(pinLength), expected)
        ? pin
        : null;
  }
}

/// Compares two strings without stopping at the first difference, so how long
/// the comparison takes says nothing about how much of a secret was right.
bool constantTimeEquals(String a, String b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return diff == 0;
}

/// Path of the authenticated control channel.
const String controlPath = '/ws';

/// Path of the pairing channel, served only while the host's pairing window
/// is open.
const String pairingPath = '/pair';

/// The secure WebSocket endpoint for [path] on a host.
Uri hostUri(String address, int port, String path) =>
    Uri(scheme: 'wss', host: address, port: port, path: path);

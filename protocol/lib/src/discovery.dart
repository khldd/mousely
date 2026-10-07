import 'dart:convert';

import 'enums.dart';

/// UDP port the host broadcasts its presence on. The phone listens here to
/// populate its "nearby devices" list without the user typing an IP address.
const int discoveryPort = 47654;

/// Default TCP port for the WebSocket control channel.
const int defaultControlPort = 47655;

/// Magic prefix so we ignore unrelated broadcast traffic on a busy network.
const String discoveryMagic = 'MOUSELY/1';

/// How often the host re-broadcasts. Short enough that a PC appears in the
/// list almost immediately, long enough to stay invisible in network noise.
const Duration discoveryInterval = Duration(milliseconds: 1200);

/// A host advertising itself on the local network.
class HostBeacon {
  const HostBeacon({
    required this.hostName,
    required this.hostId,
    required this.address,
    required this.port,
    required this.version,
    this.requiresPairing = true,
  });

  /// Human-readable computer name, shown in the app's device list.
  final String hostName;

  /// Stable per-installation id, so a PC keeps its identity across IP changes.
  final String hostId;

  /// IPv4 address the app should connect to.
  final String address;

  /// TCP port of the WebSocket server.
  final int port;

  final String version;

  /// False once this host has at least one paired device, purely so the app
  /// can hint "tap to reconnect" instead of "tap to pair".
  final bool requiresPairing;

  String encode() => jsonEncode({
        'm': discoveryMagic,
        'name': hostName,
        'id': hostId,
        'ip': address,
        'port': port,
        'v': version,
        'pair': requiresPairing,
      });

  /// Returns null for any datagram that is not a well-formed Mousely beacon,
  /// so a stray broadcast on the LAN is ignored rather than throwing.
  static HostBeacon? tryDecode(List<int> datagram) {
    try {
      final decoded = jsonDecode(utf8.decode(datagram));
      if (decoded is! Map<String, dynamic>) return null;
      if (decoded['m'] != discoveryMagic) return null;
      final port = (decoded['port'] as num?)?.toInt();
      final ip = decoded['ip'] as String?;
      final id = decoded['id'] as String?;
      if (port == null || ip == null || id == null) return null;
      return HostBeacon(
        hostName: decoded['name'] as String? ?? ip,
        hostId: id,
        address: ip,
        port: port,
        version: decoded['v'] as String? ?? '?',
        requiresPairing: decoded['pair'] as bool? ?? true,
      );
    } on FormatException {
      return null;
    } on ProtocolError {
      return null;
    }
  }

  /// The WebSocket endpoint derived from this beacon.
  Uri get controlUri => Uri(scheme: 'ws', host: address, port: port, path: '/ws');

  @override
  bool operator ==(Object other) => other is HostBeacon && other.hostId == hostId;

  @override
  int get hashCode => hostId.hashCode;
}

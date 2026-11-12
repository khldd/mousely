import 'dart:convert';

/// UDP port the host broadcasts its presence on. The phone listens here to
/// populate its "nearby devices" list without the user typing an IP address.
const int discoveryPort = 47654;

/// Default TCP port for the control channel.
const int defaultControlPort = 47655;

/// Magic prefix so we ignore unrelated broadcast traffic on a busy network.
const String discoveryMagic = 'MOUSELY/2';

/// How often the host re-broadcasts. Short enough that a PC appears in the
/// list almost immediately, long enough to stay invisible in network noise.
const Duration discoveryInterval = Duration(milliseconds: 1200);

/// A host advertising itself on the local network.
///
/// A beacon is an unauthenticated UDP packet anyone on the network can forge,
/// so it is treated purely as a hint about *where* to look. It deliberately
/// says very little, and nothing in it is trusted: the address is taken from
/// the packet's real source, and the phone only ever talks to a host whose
/// certificate matches the one pinned at pairing.
class HostBeacon {
  const HostBeacon({
    required this.hostId,
    required this.address,
    required this.port,
    required this.protocol,
    this.hostName,
    this.pairingOpen = false,
  });

  /// Stable per-installation id, so a PC keeps its identity across IP changes.
  final String hostId;

  /// Where the datagram actually came from.
  final String address;

  /// TCP port of the control channel.
  final int port;

  /// Protocol version the host speaks.
  final int protocol;

  /// Computer name. Only announced while the host's pairing window is open;
  /// a paired phone already knows the name of its own PC.
  final String? hostName;

  /// True while the user has opened "Pair a phone" on the PC.
  final bool pairingOpen;

  /// Encodes the payload. The address is not part of it — see [tryDecode].
  static String encodePayload({
    required String hostId,
    required int port,
    required int protocol,
    String? hostName,
    bool pairingOpen = false,
  }) =>
      jsonEncode({
        'm': discoveryMagic,
        'id': hostId,
        'port': port,
        'v': protocol,
        if (pairingOpen) 'pair': true,
        if (pairingOpen && hostName != null) 'name': hostName,
      });

  /// Returns null for any datagram that is not a well-formed Mousely beacon,
  /// so a stray broadcast on the LAN is ignored rather than throwing.
  ///
  /// [sourceAddress] is the address the packet arrived from. A payload cannot
  /// redirect the phone to some other machine by naming a different one.
  static HostBeacon? tryDecode(
    List<int> datagram, {
    required String sourceAddress,
  }) {
    if (datagram.length > 512) return null;
    try {
      final decoded = jsonDecode(utf8.decode(datagram));
      if (decoded is! Map<String, dynamic>) return null;
      if (decoded['m'] != discoveryMagic) return null;

      final id = decoded['id'];
      final port = decoded['port'];
      final version = decoded['v'];
      if (id is! String || id.isEmpty || id.length > 64) return null;
      if (port is! int || port < 1 || port > 65535) return null;
      if (version is! int) return null;

      final name = decoded['name'];
      return HostBeacon(
        hostId: id,
        address: sourceAddress,
        port: port,
        protocol: version,
        hostName: name is String && name.isNotEmpty
            ? name.substring(0, name.length > 64 ? 64 : name.length)
            : null,
        pairingOpen: decoded['pair'] == true,
      );
    } on Object {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is HostBeacon && other.hostId == hostId;

  @override
  int get hashCode => hostId.hashCode;
}

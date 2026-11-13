import 'dart:io';

import 'pairing_store.dart';

/// How Windows classifies the network an adapter is on.
enum NetworkCategory { unknown, public, private, domain }

/// Why an adapter is, or is not, being listened on.
enum InterfaceStatus {
  listening('Listening'),
  disabledByUser('Switched off'),
  virtualAdapter('Virtual or VPN adapter'),
  publicNetwork('Public network'),
  notPrivate('Not a home or office address');

  const InterfaceStatus(this.label);
  final String label;
}

/// One IPv4 address on one network adapter.
class HostInterface {
  HostInterface({
    required this.name,
    required this.address,
    this.category = NetworkCategory.unknown,
    this.networkName,
  });

  /// Adapter name as Windows shows it, e.g. "Wi-Fi".
  final String name;
  final String address;
  final NetworkCategory category;

  /// The network's name (usually the Wi-Fi name), when Windows reports it.
  final String? networkName;

  InterfaceStatus status = InterfaceStatus.listening;

  bool get listening => status == InterfaceStatus.listening;

  /// True for the private ranges a home or office network hands out. Public
  /// addresses, link-local addresses and carrier/VPN ranges are excluded.
  bool get isPrivateAddress {
    final parts = address.split('.').map(int.tryParse).toList();
    if (parts.length != 4 || parts.contains(null)) return false;
    final a = parts[0]!;
    final b = parts[1]!;
    return a == 10 ||
        (a == 172 && b >= 16 && b <= 31) ||
        (a == 192 && b == 168);
  }

  /// Adapters created by virtual machines, containers and VPN clients. The
  /// phone is never on the far side of one of these, so listening there only
  /// widens who can reach the host.
  bool get looksVirtual {
    final lower = name.toLowerCase();
    return _virtualHints.any(lower.contains);
  }

  static const _virtualHints = [
    'vethernet',
    'wsl',
    'hyper-v',
    'virtualbox',
    'vmware',
    'vmnet',
    'docker',
    'vpn',
    'tap-',
    'tun',
    'tailscale',
    'wireguard',
    'zerotier',
    'loopback',
    'bluetooth',
    'hamachi',
  ];
}

/// Category and network name for an adapter, keyed by its IPv4 address.
typedef CategoryLookup =
    Future<Map<String, ({NetworkCategory category, String? networkName})>>
    Function();

/// Enumerates this PC's network adapters.
class NetworkProbe {
  NetworkProbe({this.categories});

  /// Supplied by the native shell, which can ask Windows whether each network
  /// is public or private. Absent in tests.
  final CategoryLookup? categories;

  Future<List<HostInterface>> list() async {
    final List<NetworkInterface> raw;
    try {
      raw = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
    } on Object {
      return [];
    }

    var lookup = <String, ({NetworkCategory category, String? networkName})>{};
    try {
      lookup = await categories?.call() ?? lookup;
    } on Object {
      // Without categories every network is treated as unknown, which the
      // selection below still restricts to private addresses.
    }

    return [
      for (final interface in raw)
        for (final address in interface.addresses)
          HostInterface(
            name: interface.name,
            address: address.address,
            category:
                lookup[address.address]?.category ?? NetworkCategory.unknown,
            networkName: lookup[address.address]?.networkName,
          ),
    ];
  }
}

/// Decides which adapters the host listens on, and records why not for the
/// rest so the UI can explain itself.
///
/// The default is deliberately narrow: only real adapters, only private
/// addresses, and never a network Windows has marked Public unless the user
/// has said that particular network is fine.
void applySelection(List<HostInterface> interfaces, HostSettings settings) {
  for (final interface in interfaces) {
    interface.status = _statusFor(interface, settings);
  }
}

InterfaceStatus _statusFor(HostInterface i, HostSettings settings) {
  if (settings.disabledAdapters.contains(i.name)) {
    return InterfaceStatus.disabledByUser;
  }
  if (!i.isPrivateAddress) return InterfaceStatus.notPrivate;
  if (i.looksVirtual && !settings.enabledAdapters.contains(i.name)) {
    return InterfaceStatus.virtualAdapter;
  }
  if (i.category == NetworkCategory.public &&
      !settings.trustedPublicNetworks.contains(i.networkName ?? i.name)) {
    return InterfaceStatus.publicNetwork;
  }
  return InterfaceStatus.listening;
}

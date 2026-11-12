import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:mousely_protocol/mousely_protocol.dart' as proto;

/// Listens for Mousely hosts broadcasting themselves on the local network.
///
/// Hosts announce roughly once a second. A host that stops announcing is
/// dropped after [_staleAfter] so the list reflects what is actually reachable
/// rather than what was reachable when the app opened.
///
/// Beacons are unauthenticated and trivially forged, so nothing here is
/// trusted: they only suggest where a PC might be. The address is always the
/// datagram's real source, and connecting still requires the certificate the
/// phone pinned while pairing.
class DiscoveryService extends ChangeNotifier {
  RawDatagramSocket? _socket;
  Timer? _sweepTimer;

  final Map<String, _Seen> _hosts = {};

  static const _staleAfter = Duration(seconds: 6);
  static const _maxHosts = 32;

  static const _net = MethodChannel('mousely/net');

  /// Called for every beacon from a host, so the link can follow a paired PC
  /// to a new address.
  void Function(proto.HostBeacon beacon)? onBeacon;

  /// Hosts seen recently, most recently seen first.
  List<proto.HostBeacon> get hosts {
    final entries = _hosts.values.toList()
      ..sort((a, b) => b.at.compareTo(a.at));
    return [for (final e in entries) e.beacon];
  }

  proto.HostBeacon? beaconFor(String hostId) => _hosts[hostId]?.beacon;

  bool get listening => _socket != null;

  String? lastError;

  Future<void> start() async {
    if (_socket != null) return;
    lastError = null;

    // Many phones drop broadcast datagrams while the screen is on battery
    // saving unless an app holds a multicast lock.
    try {
      await _net.invokeMethod<void>('acquireMulticastLock');
    } on Object {
      // Older builds or tests: discovery may still work without it.
    }

    try {
      _socket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        proto.discoveryPort,
        reuseAddress: true,
      );
      _socket!.broadcastEnabled = true;
    } on Object catch (e) {
      lastError = 'Could not listen for nearby PCs: $e';
      notifyListeners();
      return;
    }

    _socket!.listen((event) {
      if (event != RawSocketEvent.read) return;
      final datagram = _socket?.receive();
      if (datagram == null) return;
      final source = datagram.address;
      if (source.type != InternetAddressType.IPv4) return;

      final beacon = proto.HostBeacon.tryDecode(
        datagram.data,
        sourceAddress: source.address,
      );
      if (beacon == null || beacon.protocol != proto.protocolVersion) return;

      final existing = _hosts[beacon.hostId];
      if (existing == null && _hosts.length >= _maxHosts) return;
      _hosts[beacon.hostId] = _Seen(beacon, DateTime.now());
      onBeacon?.call(beacon);

      // Only repaint when something actually changed, not on every beacon.
      final old = existing?.beacon;
      if (old == null ||
          old.address != beacon.address ||
          old.hostName != beacon.hostName ||
          old.pairingOpen != beacon.pairingOpen) {
        notifyListeners();
      }
    });

    _sweepTimer = Timer.periodic(const Duration(seconds: 2), (_) => _sweep());
    notifyListeners();
  }

  void _sweep() {
    final cutoff = DateTime.now().subtract(_staleAfter);
    final before = _hosts.length;
    _hosts.removeWhere((_, seen) => seen.at.isBefore(cutoff));
    if (_hosts.length != before) notifyListeners();
  }

  Future<void> stop() async {
    _sweepTimer?.cancel();
    _sweepTimer = null;
    _socket?.close();
    _socket = null;
    _hosts.clear();
    try {
      await _net.invokeMethod<void>('releaseMulticastLock');
    } on Object {
      // Nothing held.
    }
    notifyListeners();
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}

class _Seen {
  _Seen(this.beacon, this.at);
  final proto.HostBeacon beacon;
  final DateTime at;
}

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:mousely_protocol/mousely_protocol.dart' as proto;

/// Listens for Mousely hosts broadcasting themselves on the local network.
///
/// Hosts announce roughly once a second. A host that stops announcing is
/// dropped after [_staleAfter] so the list reflects what is actually reachable
/// rather than what was reachable when the app opened.
class DiscoveryService extends ChangeNotifier {
  RawDatagramSocket? _socket;
  Timer? _sweepTimer;

  final Map<String, _Seen> _hosts = {};

  static const _staleAfter = Duration(seconds: 6);

  /// Hosts seen recently, most recently seen first.
  List<proto.HostBeacon> get hosts {
    final entries = _hosts.values.toList()
      ..sort((a, b) => b.at.compareTo(a.at));
    return [for (final e in entries) e.beacon];
  }

  bool get listening => _socket != null;

  String? lastError;

  Future<void> start() async {
    if (_socket != null) return;
    lastError = null;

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

      final beacon = proto.HostBeacon.tryDecode(datagram.data);
      if (beacon == null) return;

      final existing = _hosts[beacon.hostId];
      _hosts[beacon.hostId] = _Seen(beacon, DateTime.now());

      // Only repaint when something actually changed, not on every beacon.
      if (existing == null ||
          existing.beacon.address != beacon.address ||
          existing.beacon.hostName != beacon.hostName ||
          existing.beacon.requiresPairing != beacon.requiresPairing) {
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

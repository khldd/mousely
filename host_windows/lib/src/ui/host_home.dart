import 'package:flutter/material.dart';

import '../input_engine.dart';
import '../server.dart';
import 'theme.dart';

/// The host control panel: connection status, the pairing PIN, paired phones
/// and the pointer-feel settings.
class HostHome extends StatefulWidget {
  const HostHome({required this.server, required this.input, super.key});

  final MouselyServer server;
  final InputEngine input;

  @override
  State<HostHome> createState() => _HostHomeState();
}

class _HostHomeState extends State<HostHome> {
  MouselyServer get server => widget.server;

  @override
  void initState() {
    super.initState();
    server.addListener(_onServerChanged);
  }

  @override
  void dispose() {
    server.removeListener(_onServerChanged);
    super.dispose();
  }

  void _onServerChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final pending = server.pendingPairings;
    final connected =
        server.clients.where((c) => c.authenticated).toList();

    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 28),
          children: [
            _header(context, connected.length),
            const SizedBox(height: 20),
            if (pending.isNotEmpty) ...[
              _pairingCard(context, pending.first),
              const SizedBox(height: 16),
            ],
            _connectionCard(context, connected),
            const SizedBox(height: 16),
            _devicesCard(context),
            const SizedBox(height: 16),
            _settingsCard(context),
          ],
        ),
      ),
    );
  }

  // -------------------------------------------------------------------------

  Widget _header(BuildContext context, int connectedCount) {
    final (color, label) = switch ((server.running, connectedCount)) {
      (false, _) => (MouselyTheme.bad, 'Stopped'),
      (true, 0) => (MouselyTheme.warn, 'Waiting for a phone'),
      (true, final n) => (MouselyTheme.good, '$n phone${n == 1 ? '' : 's'} connected'),
    };

    return Row(
      children: [
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [MouselyTheme.accent, MouselyTheme.accentDim],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(11),
          ),
          child: const Icon(Icons.mouse_outlined, size: 21, color: Colors.white),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Mousely Host',
                  style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 3),
              StatusPill(color: color, label: label),
            ],
          ),
        ),
        Text('v$hostVersion', style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }

  /// The PIN a phone is waiting for. Deliberately the loudest thing on screen —
  /// the user is holding a phone and glancing at the PC.
  Widget _pairingCard(BuildContext context, ConnectedClient client) {
    final pin = client.pairing!.pin;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF1B2440), Color(0xFF161A21)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: MouselyTheme.accent.withValues(alpha: 0.45)),
      ),
      child: Column(
        children: [
          Text(
            '${client.deviceName} wants to pair',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(
            'Enter this PIN on your phone',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (final digit in pin.split(''))
                Container(
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  width: 38,
                  height: 48,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: MouselyTheme.background.withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(color: MouselyTheme.border),
                  ),
                  child: Text(
                    digit,
                    style: const TextStyle(
                      color: MouselyTheme.textPrimary,
                      fontSize: 24,
                      fontWeight: FontWeight.w600,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _connectionCard(
    BuildContext context,
    List<ConnectedClient> connected,
  ) {
    return MouselyCard(
      label: 'Connection',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (server.lastError != null) ...[
            _errorRow(context, server.lastError!),
            const SizedBox(height: 12),
          ],
          _infoRow(context, 'Port', '${server.port}'),
          const SizedBox(height: 10),
          _infoRow(
            context,
            'This PC',
            server.localAddresses.isEmpty
                ? 'No network found'
                : server.localAddresses.join('\n'),
          ),
          if (connected.isNotEmpty) ...[
            const SizedBox(height: 14),
            const Divider(color: MouselyTheme.border, height: 1),
            const SizedBox(height: 14),
            for (final client in connected)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    const Icon(Icons.smartphone,
                        size: 16, color: MouselyTheme.good),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(client.deviceName,
                          style: Theme.of(context).textTheme.bodyMedium),
                    ),
                    Text(client.remoteAddress,
                        style: Theme.of(context).textTheme.bodySmall),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _devicesCard(BuildContext context) {
    final devices = server.store.devices;

    return MouselyCard(
      label: 'Paired phones',
      child: devices.isEmpty
          ? Text(
              'No phones paired yet. Open Mousely on your phone and pick this PC.',
              style: Theme.of(context).textTheme.bodyMedium,
            )
          : Column(
              children: [
                for (final device in devices)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(device.name,
                                  style:
                                      Theme.of(context).textTheme.bodyMedium),
                              Text(
                                'Paired ${_ago(device.pairedAt)}',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Forget this phone',
                          icon: const Icon(Icons.link_off, size: 18),
                          color: MouselyTheme.textMuted,
                          onPressed: () => server.revoke(device),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }

  Widget _settingsCard(BuildContext context) {
    final settings = server.store.settings;

    return MouselyCard(
      label: 'Pointer feel',
      child: Column(
        children: [
          _slider(
            context,
            'Sensitivity',
            settings.sensitivity,
            0.4,
            4.0,
            (v) => setState(() {
              settings.sensitivity = v;
              widget.input.sensitivity = v;
            }),
          ),
          _slider(
            context,
            'Acceleration',
            settings.acceleration,
            0.0,
            1.2,
            (v) => setState(() {
              settings.acceleration = v;
              widget.input.acceleration = v;
            }),
          ),
          _slider(
            context,
            'Scroll speed',
            settings.scrollSpeed,
            0.3,
            3.0,
            (v) => setState(() {
              settings.scrollSpeed = v;
              widget.input.scrollSpeed = v;
            }),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Natural scrolling',
                        style: Theme.of(context).textTheme.bodyMedium),
                    Text('Content follows your fingers',
                        style: Theme.of(context).textTheme.bodySmall),
                  ],
                ),
              ),
              Switch(
                value: settings.naturalScrolling,
                onChanged: (v) => setState(() {
                  settings.naturalScrolling = v;
                  widget.input.naturalScrolling = v;
                  server.store.save();
                }),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // -------------------------------------------------------------------------

  Widget _slider(
    BuildContext context,
    String label,
    double value,
    double min,
    double max,
    ValueChanged<double> onChanged,
  ) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(label,
                    style: Theme.of(context).textTheme.bodyMedium),
              ),
              Text(
                value.toStringAsFixed(2),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
          Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            onChanged: onChanged,
            onChangeEnd: (_) => server.store.save(),
          ),
        ],
      );

  Widget _infoRow(BuildContext context, String label, String value) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 74,
            child: Text(label, style: Theme.of(context).textTheme.bodySmall),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
        ],
      );

  Widget _errorRow(BuildContext context, String message) => Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: MouselyTheme.bad.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: MouselyTheme.bad.withValues(alpha: 0.4)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.error_outline, size: 16, color: MouselyTheme.bad),
            const SizedBox(width: 8),
            Expanded(
              child: Text(message,
                  style: Theme.of(context).textTheme.bodyMedium),
            ),
          ],
        ),
      );

  static String _ago(DateTime time) {
    final delta = DateTime.now().difference(time);
    if (delta.inMinutes < 1) return 'just now';
    if (delta.inHours < 1) return '${delta.inMinutes}m ago';
    if (delta.inDays < 1) return '${delta.inHours}h ago';
    return '${delta.inDays}d ago';
  }
}

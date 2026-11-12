import 'dart:async';

import 'package:flutter/material.dart';

import '../input_engine.dart';
import '../net_interfaces.dart';
import '../pairing_store.dart';
import '../server.dart';
import 'qr_view.dart';
import 'theme.dart';

/// The host control panel: status and the master switch, pairing, the phones
/// that can connect and what each may do, the networks the host listens on,
/// pointer feel, and a record of recent activity.
class HostHome extends StatefulWidget {
  const HostHome({required this.server, required this.input, super.key});

  final MouselyServer server;
  final InputEngine input;

  @override
  State<HostHome> createState() => _HostHomeState();
}

class _HostHomeState extends State<HostHome> {
  MouselyServer get server => widget.server;

  /// Ticks once a second while pairing is open, for the countdown.
  Timer? _clock;
  bool _showFullLog = false;

  @override
  void initState() {
    super.initState();
    server.addListener(_onServerChanged);
    server.log.onChanged = _onServerChanged;
    _syncClock();
  }

  @override
  void dispose() {
    server.removeListener(_onServerChanged);
    server.log.onChanged = null;
    _clock?.cancel();
    super.dispose();
  }

  void _onServerChanged() {
    if (!mounted) return;
    _syncClock();
    setState(() {});
  }

  void _syncClock() {
    final open = server.pairing != null;
    if (open && _clock == null) {
      _clock = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        if (server.pairing == null) _syncClock();
        setState(() {});
      });
    } else if (!open) {
      _clock?.cancel();
      _clock = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final connected = server.clients;

    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
          children: [
            _header(context, connected.length),
            const SizedBox(height: 20),
            _pairingCard(context),
            const SizedBox(height: 20),
            if (connected.isNotEmpty) ...[
              _connectedCard(context, connected),
              const SizedBox(height: 20),
            ],
            _devicesCard(context),
            const SizedBox(height: 20),
            _networkCard(context),
            const SizedBox(height: 20),
            _settingsCard(context),
            const SizedBox(height: 20),
            _activityCard(context),
            const SizedBox(height: 16),
            Center(
              child: Text(
                'Ctrl + Alt + Shift + M disconnects every phone and pauses.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // -------------------------------------------------------------------------
  // Header and master switch
  // -------------------------------------------------------------------------

  Widget _header(BuildContext context, int connectedCount) {
    final (color, label) = switch ((server.paused, server.running, connectedCount)) {
      (true, _, _) => (MouselyTheme.textMuted, 'Paused — refusing all phones'),
      (false, false, _) => (MouselyTheme.bad, 'Not listening'),
      (false, true, 0) => (MouselyTheme.warn, 'Waiting for a phone'),
      (false, true, final n) =>
        (MouselyTheme.good, '$n phone${n == 1 ? '' : 's'} in control'),
    };

    return Row(
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [MouselyTheme.accent, MouselyTheme.accentDim],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(12),
          ),
          child: const Icon(Icons.mouse_outlined, size: 22, color: Colors.white),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Mousely Host',
                  style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 4),
              StatusPill(color: color, label: label),
            ],
          ),
        ),
        Tooltip(
          message: server.paused ? 'Resume' : 'Pause: disconnect and refuse '
              'every phone',
          child: Switch(
            value: !server.paused,
            onChanged: (on) => server.setPaused(!on),
          ),
        ),
      ],
    );
  }

  // -------------------------------------------------------------------------
  // Pairing
  // -------------------------------------------------------------------------

  Widget _pairingCard(BuildContext context) {
    final window = server.pairing;
    final invite = server.invite;
    final text = Theme.of(context).textTheme;

    if (window == null || invite == null) {
      return MouselyCard(
        label: 'Pair a phone',
        child: Row(
          children: [
            Expanded(
              child: Text(
                server.paused
                    ? 'Resume Mousely to pair a phone.'
                    : !server.running
                        ? 'Mousely is not listening on any network yet.'
                        : 'Pairing is closed. Open it only while you are '
                            'pairing, then it shuts by itself.',
                style: text.bodyMedium,
              ),
            ),
            const SizedBox(width: 12),
            FilledButton.icon(
              onPressed: server.paused || !server.running
                  ? null
                  : () => setState(() => server.openPairing()),
              icon: const Icon(Icons.qr_code_2, size: 18),
              label: const Text('Pair a phone'),
            ),
          ],
        ),
      );
    }

    final pending = window.pending;
    if (pending != null) return _approvalCard(context, pending);

    final remaining = window.remaining;
    final code = window.code;
    final grouped =
        '${code.substring(0, 3)} ${code.substring(3, 6)} ${code.substring(6)}';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF1B2440), MouselyTheme.surface],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: MouselyTheme.accent.withValues(alpha: 0.45)),
      ),
      child: Column(
        children: [
          Text('Scan with Mousely on your phone', style: text.titleMedium),
          const SizedBox(height: 4),
          Text(
            'Closes in ${remaining.inMinutes}:'
            '${(remaining.inSeconds % 60).toString().padLeft(2, '0')}',
            style: text.bodySmall,
          ),
          const SizedBox(height: 16),
          QrView(data: invite.encode()),
          const SizedBox(height: 16),
          Text('No camera? Type this code instead', style: text.bodySmall),
          const SizedBox(height: 6),
          SelectableText(
            grouped,
            style: const TextStyle(
              color: MouselyTheme.textPrimary,
              fontSize: 26,
              fontWeight: FontWeight.w600,
              letterSpacing: 2,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          if (window.attemptsLeft < MouselyServer.pairingAttempts) ...[
            const SizedBox(height: 8),
            Text(
              '${MouselyServer.pairingAttempts - window.attemptsLeft} wrong '
              'attempt${MouselyServer.pairingAttempts - window.attemptsLeft == 1 ? '' : 's'}'
              ' — ${window.attemptsLeft} left before pairing closes',
              style: const TextStyle(color: MouselyTheme.warn, fontSize: 12),
            ),
          ],
          const SizedBox(height: 12),
          TextButton(
            onPressed: server.closePairing,
            child: const Text('Stop pairing'),
          ),
        ],
      ),
    );
  }

  Widget _approvalCard(BuildContext context, PairApproval approval) {
    final text = Theme.of(context).textTheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: MouselyTheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: MouselyTheme.warn.withValues(alpha: 0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.phonelink_lock, color: MouselyTheme.warn),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Allow "${approval.deviceName}" to control this PC?',
                  style: text.titleMedium,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'It typed the correct code from ${approval.remoteAddress}. Only '
            'allow it if that is your phone and you are pairing it right now.',
            style: text.bodyMedium,
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: server.denyPairing,
                child: const Text('Deny'),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: server.approvePairing,
                child: const Text('Allow'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // -------------------------------------------------------------------------
  // Phones
  // -------------------------------------------------------------------------

  Widget _connectedCard(BuildContext context, List<ConnectedClient> clients) {
    final text = Theme.of(context).textTheme;
    return MouselyCard(
      label: 'In control now',
      child: Column(
        children: [
          for (final client in clients)
            Row(
              children: [
                const Icon(Icons.smartphone, size: 18, color: MouselyTheme.good),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(client.deviceName, style: text.titleMedium),
                      Text(
                        '${client.remoteAddress} · since '
                        '${_clock24(client.connectedAt)}',
                        style: text.bodySmall,
                      ),
                    ],
                  ),
                ),
                OutlinedButton(
                  onPressed: () => server.disconnect(client),
                  child: const Text('Disconnect'),
                ),
              ],
            ),
          const SizedBox(height: 12),
          ValueListenableBuilder<LiveStats>(
            valueListenable: server.stats,
            builder: (context, stats, _) => Text(
              stats.framesPerSecond == 0
                  ? 'Idle'
                  : '${stats.motionPerSecond} motion updates/s · input '
                      'injected in ${stats.injectMicrosAverage.toStringAsFixed(0)} µs',
              style: text.bodySmall,
            ),
          ),
        ],
      ),
    );
  }

  Widget _devicesCard(BuildContext context) {
    final devices = server.store.devices;
    final text = Theme.of(context).textTheme;

    return MouselyCard(
      label: 'Paired phones',
      child: devices.isEmpty
          ? Text(
              'No phones yet. Press "Pair a phone" and scan the code with '
              'Mousely on your phone.',
              style: text.bodyMedium,
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final device in devices) ...[
                  _deviceRow(context, device),
                  const SizedBox(height: 14),
                ],
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: () => _confirmForgetAll(context),
                    icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                    label: const Text('Forget all phones'),
                    style: TextButton.styleFrom(
                      foregroundColor: MouselyTheme.bad,
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _deviceRow(BuildContext context, PairedDevice device) {
    final text = Theme.of(context).textTheme;
    final seen = device.lastSeen;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(device.name, style: text.titleMedium),
                  Text(
                    [
                      'Paired ${_ago(device.pairedAt)}',
                      if (seen != null) 'last used ${_ago(seen)}',
                      if (device.lastAddress != null) device.lastAddress!,
                    ].join(' · '),
                    style: text.bodySmall,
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
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final permission in Permission.values)
              FilterChip(
                label: Text(permission.label),
                selected: device.allows(permission),
                showCheckmark: true,
                visualDensity: VisualDensity.compact,
                onSelected: (allowed) => server.setPermission(
                  device,
                  permission,
                  allowed: allowed,
                ),
              ),
          ],
        ),
      ],
    );
  }

  Future<void> _confirmForgetAll(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: MouselyTheme.surface,
        title: const Text('Forget every phone?'),
        content: const Text(
          'All phones are disconnected and will have to pair again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Forget all'),
          ),
        ],
      ),
    );
    if (confirmed ?? false) await server.revokeAll();
  }

  // -------------------------------------------------------------------------
  // Networks
  // -------------------------------------------------------------------------

  Widget _networkCard(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final settings = server.store.settings;
    final interfaces = server.interfaces;

    Future<void> update(void Function() change) async {
      change();
      await server.store.save();
      await server.refreshNetwork();
    }

    return MouselyCard(
      label: 'Networks',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (server.lastError != null) ...[
            _errorRow(context, server.lastError!),
            const SizedBox(height: 12),
          ],
          Text(
            'Mousely only listens on home and office networks. Phones on any '
            'other network cannot reach it.',
            style: text.bodySmall,
          ),
          const SizedBox(height: 10),
          if (interfaces.isEmpty)
            Text('No network found', style: text.bodyMedium),
          for (final i in interfaces)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Icon(
                    i.listening ? Icons.wifi : Icons.wifi_off,
                    size: 18,
                    color: i.listening
                        ? MouselyTheme.good
                        : MouselyTheme.textMuted,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${i.name}${i.networkName == null ? '' : ' · ${i.networkName}'}',
                          style: text.bodyMedium,
                        ),
                        Text(
                          '${i.address}:${server.port} · ${i.status.label}',
                          style: text.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  if (i.status == InterfaceStatus.publicNetwork)
                    TextButton(
                      onPressed: () => update(() => settings
                          .trustedPublicNetworks
                          .add(i.networkName ?? i.name)),
                      child: const Text('Trust'),
                    )
                  else if (i.status != InterfaceStatus.notPrivate)
                    Switch(
                      value: i.listening,
                      onChanged: (on) => update(() {
                        settings.disabledAdapters.remove(i.name);
                        settings.enabledAdapters.remove(i.name);
                        settings.trustedPublicNetworks
                            .remove(i.networkName ?? i.name);
                        if (!on) {
                          settings.disabledAdapters.add(i.name);
                        } else if (i.looksVirtual) {
                          settings.enabledAdapters.add(i.name);
                        }
                      }),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  // -------------------------------------------------------------------------
  // Pointer feel
  // -------------------------------------------------------------------------

  Widget _settingsCard(BuildContext context) {
    final settings = server.store.settings;

    return MouselyCard(
      label: 'Pointer feel',
      child: Column(
        children: [
          _slider(
            context,
            'Speed',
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
  // Activity
  // -------------------------------------------------------------------------

  Widget _activityCard(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final entries = server.log.entries;
    final shown = _showFullLog ? entries : entries.take(6).toList();

    return MouselyCard(
      label: 'Recent activity',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (entries.isEmpty)
            Text('Nothing yet.', style: text.bodyMedium),
          for (final entry in shown)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 64,
                    child: Text(_clock24(entry.at), style: text.bodySmall),
                  ),
                  Icon(
                    entry.warning ? Icons.warning_amber : Icons.circle,
                    size: entry.warning ? 14 : 6,
                    color: entry.warning
                        ? MouselyTheme.warn
                        : MouselyTheme.textMuted,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${entry.event}${entry.detail.isEmpty ? '' : ' — ${entry.detail}'}',
                      style: text.bodySmall?.copyWith(
                        color: entry.warning
                            ? MouselyTheme.textSecondary
                            : null,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (entries.length > 6)
            TextButton(
              onPressed: () => setState(() => _showFullLog = !_showFullLog),
              child: Text(_showFullLog ? 'Show less' : 'Show all'),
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
                '${(value / ((min + max) / 2) * 100).round()}%',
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

  Widget _errorRow(BuildContext context, String message) => Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: MouselyTheme.bad.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(10),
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

  static String _clock24(DateTime time) =>
      '${time.hour.toString().padLeft(2, '0')}:'
      '${time.minute.toString().padLeft(2, '0')}';

  static String _ago(DateTime time) {
    final delta = DateTime.now().difference(time);
    if (delta.inMinutes < 1) return 'just now';
    if (delta.inHours < 1) return '${delta.inMinutes}m ago';
    if (delta.inDays < 1) return '${delta.inHours}h ago';
    return '${delta.inDays}d ago';
  }
}

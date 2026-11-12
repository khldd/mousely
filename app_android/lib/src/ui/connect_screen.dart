import 'package:flutter/material.dart';
import 'package:mousely_protocol/mousely_protocol.dart' as proto;

import '../connection.dart';
import '../discovery.dart';
import '../storage.dart';
import 'pair_screens.dart';
import 'theme.dart';

/// Your PCs, and pairing a new one.
///
/// A returning user rarely sees this: the app connects to the last PC on
/// launch. It appears on first run, after "Disconnect", and when the link has
/// given up for a reason the user needs to act on.
class ConnectScreen extends StatefulWidget {
  const ConnectScreen({
    required this.link,
    required this.discovery,
    required this.storage,
    super.key,
  });

  final MouselyLink link;
  final DiscoveryService discovery;
  final Storage storage;

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  MouselyLink get link => widget.link;

  /// Shown under the scan button after a pairing attempt fails.
  String? _pairError;
  bool _pairing = false;

  @override
  void initState() {
    super.initState();
    widget.discovery.addListener(_refresh);
    link.addListener(_refresh);
  }

  @override
  void dispose() {
    widget.discovery.removeListener(_refresh);
    link.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  // -------------------------------------------------------------------------
  // Actions
  // -------------------------------------------------------------------------

  Future<void> _scan() async {
    final invite = await Navigator.of(context).push<proto.PairingInvite>(
      MaterialPageRoute(builder: (_) => const ScanInviteScreen()),
    );
    if (invite == null || !mounted) return;
    setState(() {
      _pairing = true;
      _pairError = null;
    });
    final outcome = await link.pairWithInvite(invite);
    if (!mounted) return;
    setState(() {
      _pairing = false;
      _pairError = outcome == PairOutcome.paired ||
              outcome == PairOutcome.cancelled
          ? null
          : describeOutcome(outcome);
    });
  }

  Future<void> _typeCode({
    required String address,
    required int port,
    String? hostName,
  }) async {
    setState(() => _pairError = null);
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => CodePairScreen(
          link: link,
          address: address,
          port: port,
          hostName: hostName,
        ),
      ),
    );
  }

  Future<void> _typeCodeManually() async {
    final controller = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: MouselyTheme.surface,
        title: const Text('PC address',
            style: TextStyle(color: MouselyTheme.textPrimary, fontSize: 17)),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          style: const TextStyle(color: MouselyTheme.textPrimary),
          decoration: const InputDecoration(
            hintText: '192.168.1.20',
            helperText: 'Shown under "Networks" in Mousely Host',
          ),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('Next'),
          ),
        ],
      ),
    );
    controller.dispose();

    final input = result?.trim();
    if (input == null || input.isEmpty || !mounted) return;
    final parts = input.split(':');
    await _typeCode(
      address: parts.first,
      port: parts.length > 1
          ? int.tryParse(parts[1]) ?? proto.defaultControlPort
          : proto.defaultControlPort,
    );
  }

  Future<void> _forget(SavedHost host) async {
    if (link.currentHost?.hostId == host.hostId) await link.disconnect();
    await widget.storage.forgetHost(host.hostId);
    _refresh();
  }

  // -------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final saved = widget.storage.hosts;
    final savedIds = {for (final h in saved) h.hostId};
    final pairable = widget.discovery.hosts
        .where((b) => b.pairingOpen && !savedIds.contains(b.hostId))
        .toList();

    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 28, 20, 32),
          children: [
            _brand(context),
            const SizedBox(height: 28),
            if (link.state == LinkState.failed) ...[
              _failureBanner(context),
              const SizedBox(height: 20),
            ],
            if (saved.isNotEmpty) ...[
              Text('YOUR PCS', style: text.labelLarge),
              const SizedBox(height: 10),
              for (final host in saved)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _HostTile(
                    title: host.hostName,
                    subtitle: widget.discovery.beaconFor(host.hostId) != null
                        ? 'Nearby'
                        : 'Last seen at ${host.lastAddress}',
                    online: widget.discovery.beaconFor(host.hostId) != null,
                    busy: link.currentHost?.hostId == host.hostId &&
                        link.state == LinkState.connecting,
                    onTap: () => link.connectTo(host),
                    onForget: () => _forget(host),
                  ),
                ),
              const SizedBox(height: 18),
            ],
            Text('ADD A PC', style: text.labelLarge),
            const SizedBox(height: 10),
            MouselyButton(
              icon: Icons.qr_code_scanner,
              label: _pairing ? 'Pairing…' : 'Scan the code on your PC',
              active: true,
              height: 60,
              onPressed: _pairing ? () {} : _scan,
            ),
            if (_pairError != null) ...[
              const SizedBox(height: 10),
              Text(
                _pairError!,
                style: const TextStyle(color: MouselyTheme.bad, fontSize: 13),
              ),
            ],
            const SizedBox(height: 10),
            for (final beacon in pairable)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _HostTile(
                  title: beacon.hostName ?? beacon.address,
                  subtitle: 'Ready to pair · type its code',
                  online: true,
                  onTap: () => _typeCode(
                    address: beacon.address,
                    port: beacon.port,
                    hostName: beacon.hostName,
                  ),
                ),
              ),
            MouselyButton(
              icon: Icons.dialpad,
              label: 'Type a code instead',
              compact: true,
              height: 50,
              onPressed: _typeCodeManually,
            ),
            const SizedBox(height: 20),
            _howTo(context),
          ],
        ),
      ),
    );
  }

  Widget _brand(BuildContext context) => Column(
        children: [
          Container(
            width: 62,
            height: 62,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF6C8CFF), Color(0xFF4C68D8)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(18),
              boxShadow: [
                BoxShadow(
                  color: MouselyTheme.accent.withValues(alpha: 0.35),
                  blurRadius: 26,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: const Icon(Icons.mouse_outlined,
                size: 32, color: Colors.white),
          ),
          const SizedBox(height: 16),
          Text('Mousely', style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 6),
          Text(
            'Control your PC from your phone',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ],
      );

  Widget _failureBanner(BuildContext context) {
    final host = link.currentHost;
    final revoked = link.failure == LinkFailure.revoked ||
        link.failure == LinkFailure.identityChanged;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: MouselyTheme.bad.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: MouselyTheme.bad.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                link.failure == LinkFailure.identityChanged
                    ? Icons.gpp_maybe_outlined
                    : Icons.error_outline,
                size: 18,
                color: MouselyTheme.bad,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  link.message ?? 'Could not connect.',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => link.disconnect(),
                child: const Text('Dismiss'),
              ),
              if (revoked && host != null)
                TextButton(
                  onPressed: () async {
                    await _forget(host);
                    await _scan();
                  },
                  child: const Text('Pair again'),
                )
              else
                TextButton(
                  onPressed: link.retry,
                  child: const Text('Retry'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _howTo(BuildContext context) {
    final text = Theme.of(context).textTheme;
    Widget step(String n, String body) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 20,
                height: 20,
                alignment: Alignment.center,
                decoration: const BoxDecoration(
                  color: MouselyTheme.surfaceHigh,
                  shape: BoxShape.circle,
                ),
                child: Text(n,
                    style: const TextStyle(
                        color: MouselyTheme.textSecondary, fontSize: 11)),
              ),
              const SizedBox(width: 10),
              Expanded(child: Text(body, style: text.bodySmall)),
            ],
          ),
        );

    return MouselyCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          step('1', 'Run Mousely Host on your PC, on the same Wi-Fi as this '
              'phone.'),
          step('2', 'In Mousely Host, press "Pair a phone".'),
          step('3', 'Scan the code it shows. Pairing closes again by itself.'),
        ],
      ),
    );
  }
}

class _HostTile extends StatelessWidget {
  const _HostTile({
    required this.title,
    required this.subtitle,
    required this.online,
    required this.onTap,
    this.onForget,
    this.busy = false,
  });

  final String title;
  final String subtitle;
  final bool online;
  final bool busy;
  final VoidCallback onTap;
  final VoidCallback? onForget;

  @override
  Widget build(BuildContext context) => Material(
        color: MouselyTheme.surface,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: online
                    ? MouselyTheme.accent.withValues(alpha: 0.32)
                    : MouselyTheme.border,
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: MouselyTheme.surfaceHigh,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: busy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(
                          Icons.desktop_windows_outlined,
                          size: 19,
                          color: online
                              ? MouselyTheme.good
                              : MouselyTheme.textMuted,
                        ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 2),
                      Text(subtitle,
                          style: Theme.of(context).textTheme.bodySmall),
                    ],
                  ),
                ),
                if (onForget != null)
                  PopupMenuButton<void>(
                    tooltip: 'More',
                    icon: const Icon(Icons.more_vert,
                        size: 20, color: MouselyTheme.textMuted),
                    color: MouselyTheme.surfaceHigh,
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        onTap: onForget,
                        child: const Text('Forget this PC'),
                      ),
                    ],
                  )
                else
                  const Padding(
                    padding: EdgeInsets.only(right: 8),
                    child: Icon(Icons.chevron_right,
                        color: MouselyTheme.textMuted, size: 20),
                  ),
              ],
            ),
          ),
        ),
      );
}

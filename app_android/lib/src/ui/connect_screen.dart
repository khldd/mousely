import 'package:flutter/material.dart';
import 'package:mousely_protocol/mousely_protocol.dart' as proto;
import 'package:mousely_ui/mousely_ui.dart';

import '../connection.dart';
import '../discovery.dart';
import '../storage.dart';
import 'pair_screens.dart';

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
      _pairError =
          outcome == PairOutcome.paired || outcome == PairOutcome.cancelled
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
        title: const Text('PC address'),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          style: MType.bodyStrong,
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
          FilledButton(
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
    final confirmed = await showMConfirm(
      context,
      title: 'Forget ${host.hostName}?',
      message: 'You will need to pair again to use it.',
      confirmLabel: 'Forget',
      destructive: true,
    );
    if (!confirmed) return;
    if (link.currentHost?.hostId == host.hostId) await link.disconnect();
    await widget.storage.forgetHost(host.hostId);
    _refresh();
  }

  // -------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final saved = widget.storage.hosts;
    final savedIds = {for (final h in saved) h.hostId};
    final pairable = widget.discovery.hosts
        .where((b) => b.pairingOpen && !savedIds.contains(b.hostId))
        .toList();
    final searching = pairable.isEmpty &&
        saved.every((h) => widget.discovery.beaconFor(h.hostId) == null);

    final content = [
      const SizedBox(height: MSpace.xxl),
      _Header(searching: searching && widget.discovery.listening),
      const SizedBox(height: MSpace.xxxl),
      if (link.state == LinkState.failed) ...[
        _failureBanner(),
        const SizedBox(height: MSpace.xl),
      ],
      if (saved.isNotEmpty) ...[
        const MSectionLabel('Your PCs'),
        for (final host in saved) ...[
          _HostTile(
            title: host.hostName,
            subtitle: widget.discovery.beaconFor(host.hostId) != null
                ? 'Nearby · tap to connect'
                : 'Last seen at ${host.lastAddress}',
            online: widget.discovery.beaconFor(host.hostId) != null,
            busy: link.currentHost?.hostId == host.hostId &&
                link.state == LinkState.connecting,
            onTap: () => link.connectTo(host),
            onForget: () => _forget(host),
          ),
          const SizedBox(height: MSpace.sm),
        ],
        const SizedBox(height: MSpace.lg),
      ],
      const MSectionLabel('Add a PC'),
      MButton(
        label: _pairing ? 'Pairing…' : 'Scan the code on your PC',
        icon: Icons.qr_code_scanner_rounded,
        kind: MButtonKind.primary,
        height: 56,
        busy: _pairing,
        onPressed: _scan,
      ),
      AnimatedSize(
        duration: MMotion.medium,
        child: _pairError == null
            ? const SizedBox(width: double.infinity)
            : Padding(
                padding: const EdgeInsets.only(top: MSpace.md),
                child: MBanner(
                  kind: MBannerKind.error,
                  message: _pairError!,
                ),
              ),
      ),
      const SizedBox(height: MSpace.sm),
      for (final beacon in pairable) ...[
        _HostTile(
          title: beacon.hostName ?? beacon.address,
          subtitle: 'Ready to pair · type its code',
          online: true,
          onTap: () => _typeCode(
            address: beacon.address,
            port: beacon.port,
            hostName: beacon.hostName,
          ),
        ),
        const SizedBox(height: MSpace.sm),
      ],
      MButton(
        label: 'Type a code instead',
        icon: Icons.dialpad_rounded,
        kind: MButtonKind.ghost,
        height: 48,
        onPressed: _typeCodeManually,
      ),
      const SizedBox(height: MSpace.xl),
      const _HowTo(),
      const SizedBox(height: MSpace.xxl),
    ];

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            // On a tablet or in landscape, a comfortable column rather than a
            // line of text stretched across the screen.
            constraints: const BoxConstraints(maxWidth: 520),
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: MSpace.xl),
              children: content,
            ),
          ),
        ),
      ),
    );
  }

  Widget _failureBanner() {
    final host = link.currentHost;
    final needsPairing = link.failure == LinkFailure.revoked ||
        link.failure == LinkFailure.identityChanged;

    return MBanner(
      kind: link.failure == LinkFailure.identityChanged
          ? MBannerKind.warning
          : MBannerKind.error,
      icon: link.failure == LinkFailure.identityChanged
          ? Icons.gpp_maybe_rounded
          : null,
      title: host == null ? null : 'Could not connect to ${host.hostName}',
      message: link.message ?? 'Could not connect.',
      actions: [
        TextButton(
          onPressed: link.disconnect,
          child: const Text('Dismiss'),
        ),
        if (needsPairing && host != null)
          TextButton(
            onPressed: () async {
              await widget.storage.forgetHost(host.hostId);
              await link.disconnect();
              await _scan();
            },
            child: const Text('Pair again'),
          )
        else
          TextButton(onPressed: link.retry, child: const Text('Retry')),
      ],
    );
  }
}

/// The brand mark, with radar rings while the phone looks for PCs.
class _Header extends StatefulWidget {
  const _Header({required this.searching});

  final bool searching;

  @override
  State<_Header> createState() => _HeaderState();
}

class _HeaderState extends State<_Header> with SingleTickerProviderStateMixin {
  late final AnimationController _radar = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  );

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(_Header old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    // Respect "remove animations" in the phone's accessibility settings.
    final reduce = WidgetsBinding
        .instance.platformDispatcher.accessibilityFeatures.disableAnimations;
    if (widget.searching && !reduce) {
      if (!_radar.isAnimating) _radar.repeat();
    } else {
      _radar.stop();
    }
  }

  @override
  void dispose() {
    _radar.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
        children: [
          SizedBox(
            width: 180,
            height: 120,
            child: Stack(
              alignment: Alignment.center,
              children: [
                if (widget.searching)
                  AnimatedBuilder(
                    animation: _radar,
                    builder: (context, _) => CustomPaint(
                      size: const Size(180, 120),
                      painter: _RadarPainter(_radar.value),
                    ),
                  ),
                const MBrandMark(size: 68),
              ],
            ),
          ),
          const SizedBox(height: MSpace.lg),
          const Text('Mousely', style: MType.display),
          const SizedBox(height: MSpace.xs),
          AnimatedSwitcher(
            duration: MMotion.medium,
            child: Text(
              widget.searching
                  ? 'Looking for your PC on this Wi-Fi…'
                  : 'Your PC, from your phone',
              key: ValueKey(widget.searching),
              style: MType.body,
            ),
          ),
        ],
      );
}

class _RadarPainter extends CustomPainter {
  _RadarPainter(this.t);

  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    for (var i = 0; i < 3; i++) {
      final p = (t + i / 3) % 1;
      canvas.drawCircle(
        center,
        34 + p * 56,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = MColors.accent.withValues(alpha: 0.4 * (1 - p)),
      );
    }
  }

  @override
  bool shouldRepaint(_RadarPainter old) => old.t != t;
}

class _HowTo extends StatelessWidget {
  const _HowTo();

  @override
  Widget build(BuildContext context) {
    Widget step(int n, String text) => Padding(
          padding: const EdgeInsets.only(bottom: MSpace.md),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 22,
                height: 22,
                alignment: Alignment.center,
                decoration: const BoxDecoration(
                  color: MColors.surfaceTop,
                  shape: BoxShape.circle,
                ),
                child: Text('$n',
                    style: MType.caption.copyWith(
                        color: MColors.textSecondary,
                        fontWeight: FontWeight.w700)),
              ),
              const SizedBox(width: MSpace.md),
              Expanded(child: Text(text, style: MType.body)),
            ],
          ),
        );

    return MCard(
      label: 'How to pair',
      padding: const EdgeInsets.fromLTRB(
          MSpace.lg, MSpace.lg, MSpace.lg, MSpace.xs),
      child: Column(
        children: [
          step(1, 'Run Mousely Host on your PC, on the same Wi-Fi as this '
              'phone.'),
          step(2, 'In Mousely Host, press "Pair a phone".'),
          step(3, 'Scan the code it shows. Pairing closes again by itself, '
              'and everything between the two is encrypted.'),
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
  Widget build(BuildContext context) => MPressable(
        onTap: onTap,
        semanticLabel: '$title. $subtitle',
        child: AnimatedContainer(
          duration: MMotion.medium,
          padding: const EdgeInsets.fromLTRB(
              MSpace.lg, MSpace.md, MSpace.xs, MSpace.md),
          decoration: BoxDecoration(
            color: MColors.surface,
            borderRadius: MRadius.large,
            border: Border.all(
              color: online
                  ? MColors.accent.withValues(alpha: 0.35)
                  : MColors.border,
            ),
          ),
          child: Row(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  MIconTile(
                    Icons.desktop_windows_rounded,
                    color: online ? MColors.accent : MColors.textMuted,
                    size: 44,
                  ),
                  if (online)
                    const Positioned(
                      right: -3,
                      bottom: -3,
                      child: MStatusDot(color: MColors.good),
                    ),
                ],
              ),
              const SizedBox(width: MSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        overflow: TextOverflow.ellipsis, style: MType.title),
                    const SizedBox(height: MSpace.xxs),
                    Text(subtitle, style: MType.caption),
                  ],
                ),
              ),
              if (busy)
                const Padding(
                  padding: EdgeInsets.all(MSpace.md),
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              else if (onForget != null)
                PopupMenuButton<void>(
                  tooltip: 'More',
                  icon: const Icon(Icons.more_vert_rounded,
                      color: MColors.textMuted),
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      onTap: onForget,
                      child: const Text('Forget this PC'),
                    ),
                  ],
                )
              else
                const Padding(
                  padding: EdgeInsets.only(right: MSpace.sm),
                  child: Icon(Icons.chevron_right_rounded,
                      color: MColors.textMuted),
                ),
            ],
          ),
        ),
      );
}

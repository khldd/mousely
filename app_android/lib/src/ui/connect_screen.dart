import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mousely_protocol/mousely_protocol.dart' as proto;

import '../connection.dart';
import '../discovery.dart';
import '../storage.dart';
import 'theme.dart';

/// Device picker and pairing.
///
/// The happy path is that the PC is already broadcasting and appears in the
/// list within a second of opening the app, so the only thing asked of the
/// user is a tap. Manual entry exists for networks that block broadcast.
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
  @override
  void initState() {
    super.initState();
    widget.discovery.addListener(_refresh);
    widget.link.addListener(_refresh);
  }

  @override
  void dispose() {
    widget.discovery.removeListener(_refresh);
    widget.link.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    if (widget.link.state == LinkState.awaitingPin) {
      return _PinScreen(link: widget.link);
    }

    final discovered = widget.discovery.hosts;
    final saved = widget.storage.hosts;
    final discoveredIds = {for (final h in discovered) h.hostId};
    final offlineSaved =
        saved.where((h) => !discoveredIds.contains(h.hostId)).toList();

    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 28, 20, 32),
          children: [
            _brand(context),
            const SizedBox(height: 32),
            if (widget.link.state == LinkState.connecting ||
                widget.link.state == LinkState.failed)
              Padding(
                padding: const EdgeInsets.only(bottom: 18),
                child: _statusBanner(context),
              ),
            Row(
              children: [
                Text('Nearby PCs',
                    style: Theme.of(context).textTheme.labelLarge),
                const SizedBox(width: 10),
                if (discovered.isEmpty)
                  const SizedBox(
                    width: 11,
                    height: 11,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.6,
                      color: MouselyTheme.textMuted,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            if (discovered.isEmpty)
              _emptyState(context)
            else
              for (final host in discovered)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _HostTile(
                    title: host.hostName,
                    subtitle: '${host.address}:${host.port}',
                    paired: widget.storage.hostById(host.hostId) != null,
                    online: true,
                    onTap: () => widget.link.connectToBeacon(host),
                  ),
                ),
            if (offlineSaved.isNotEmpty) ...[
              const SizedBox(height: 22),
              Text('Paired before',
                  style: Theme.of(context).textTheme.labelLarge),
              const SizedBox(height: 10),
              for (final host in offlineSaved)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _HostTile(
                    title: host.hostName,
                    subtitle: 'Last seen at ${host.lastAddress}',
                    paired: true,
                    online: false,
                    onTap: () => widget.link.connectToSaved(host),
                    onForget: () async {
                      await widget.storage.forgetHost(host.hostId);
                      _refresh();
                    },
                  ),
                ),
            ],
            const SizedBox(height: 24),
            MouselyButton(
              icon: Icons.keyboard_alt_outlined,
              label: 'Enter an address manually',
              compact: true,
              height: 52,
              onPressed: _manualConnect,
            ),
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

  Widget _statusBanner(BuildContext context) {
    final failed = widget.link.state == LinkState.failed;
    final color = failed ? MouselyTheme.bad : MouselyTheme.accent;

    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          if (failed)
            const Icon(Icons.error_outline, size: 17, color: MouselyTheme.bad)
          else
            const SizedBox(
              width: 15,
              height: 15,
              child: CircularProgressIndicator(
                  strokeWidth: 1.8, color: MouselyTheme.accent),
            ),
          const SizedBox(width: 11),
          Expanded(
            child: Text(
              widget.link.message ?? '',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
        ],
      ),
    );
  }

  Widget _emptyState(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(vertical: 26, horizontal: 18),
        decoration: BoxDecoration(
          color: MouselyTheme.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: MouselyTheme.border),
        ),
        child: Column(
          children: [
            const Icon(Icons.wifi_find_outlined,
                size: 28, color: MouselyTheme.textMuted),
            const SizedBox(height: 12),
            Text(
              'Looking for your PC',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(
              'Make sure Mousely Host is running and that your phone and PC '
              'are on the same Wi-Fi network.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      );

  Future<void> _manualConnect() async {
    final controller = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: MouselyTheme.surface,
        title: const Text('Connect to a PC',
            style: TextStyle(color: MouselyTheme.textPrimary, fontSize: 17)),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: TextInputType.text,
          style: const TextStyle(color: MouselyTheme.textPrimary),
          decoration: InputDecoration(
            hintText: '192.168.1.20',
            hintStyle: const TextStyle(color: MouselyTheme.textMuted),
            helperText: 'The address shown in Mousely Host',
            helperStyle: const TextStyle(color: MouselyTheme.textMuted),
            enabledBorder: OutlineInputBorder(
              borderSide: const BorderSide(color: MouselyTheme.border),
              borderRadius: BorderRadius.circular(10),
            ),
            focusedBorder: OutlineInputBorder(
              borderSide: const BorderSide(color: MouselyTheme.accent),
              borderRadius: BorderRadius.circular(10),
            ),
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
            child: const Text('Connect'),
          ),
        ],
      ),
    );

    final address = result?.trim();
    if (address == null || address.isEmpty) return;

    // Accept "host" or "host:port".
    final parts = address.split(':');
    await widget.link.connectManual(
      parts.first,
      parts.length > 1
          ? int.tryParse(parts[1]) ?? proto.defaultControlPort
          : proto.defaultControlPort,
    );
  }
}

class _HostTile extends StatelessWidget {
  const _HostTile({
    required this.title,
    required this.subtitle,
    required this.paired,
    required this.online,
    required this.onTap,
    this.onForget,
  });

  final String title;
  final String subtitle;
  final bool paired;
  final bool online;
  final VoidCallback onTap;
  final VoidCallback? onForget;

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 14),
          decoration: BoxDecoration(
            color: MouselyTheme.surface,
            borderRadius: BorderRadius.circular(15),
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
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(
                  Icons.desktop_windows_outlined,
                  size: 19,
                  color: online
                      ? MouselyTheme.good
                      : MouselyTheme.textMuted,
                ),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        if (paired) ...[
                          const SizedBox(width: 7),
                          const Icon(Icons.link,
                              size: 13, color: MouselyTheme.good),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(subtitle,
                        style: Theme.of(context).textTheme.bodySmall),
                  ],
                ),
              ),
              if (onForget != null)
                IconButton(
                  icon: const Icon(Icons.close, size: 17),
                  color: MouselyTheme.textMuted,
                  onPressed: onForget,
                )
              else
                const Icon(Icons.chevron_right,
                    color: MouselyTheme.textMuted, size: 20),
            ],
          ),
        ),
      );
}

/// Six-digit PIN entry with its own keypad, so the OS keyboard never covers
/// the digits the user is copying from the PC.
class _PinScreen extends StatefulWidget {
  const _PinScreen({required this.link});

  final MouselyLink link;

  @override
  State<_PinScreen> createState() => _PinScreenState();
}

class _PinScreenState extends State<_PinScreen> {
  String _pin = '';

  @override
  void didUpdateWidget(_PinScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.link.pinRejected && _pin.length == 6) {
      setState(() => _pin = '');
    }
  }

  void _press(String digit) {
    if (_pin.length >= 6) return;
    HapticFeedback.selectionClick();
    setState(() => _pin += digit);

    if (_pin.length == 6) {
      widget.link.submitPin(_pin);
      // Clear shortly after so a rejected PIN leaves an empty box to retype.
      Future.delayed(const Duration(milliseconds: 600), () {
        if (mounted && widget.link.state == LinkState.awaitingPin) {
          setState(() => _pin = '');
        }
      });
    }
  }

  void _backspace() {
    if (_pin.isEmpty) return;
    HapticFeedback.selectionClick();
    setState(() => _pin = _pin.substring(0, _pin.length - 1));
  }

  @override
  Widget build(BuildContext context) {
    final rejected = widget.link.pinRejected;

    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Column(
            children: [
              const SizedBox(height: 40),
              Text('Pair with your PC',
                  style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 8),
              Text(
                widget.link.message ?? 'Enter the PIN shown on your PC',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color:
                      rejected ? MouselyTheme.bad : MouselyTheme.textSecondary,
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 34),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 0; i < 6; i++)
                    Container(
                      margin: const EdgeInsets.symmetric(horizontal: 4),
                      width: 42,
                      height: 54,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: MouselyTheme.surface,
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(
                          color: rejected
                              ? MouselyTheme.bad.withValues(alpha: 0.6)
                              : i < _pin.length
                                  ? MouselyTheme.accent
                                  : MouselyTheme.border,
                        ),
                      ),
                      child: Text(
                        i < _pin.length ? _pin[i] : '',
                        style: const TextStyle(
                          color: MouselyTheme.textPrimary,
                          fontSize: 24,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                ],
              ),
              const Spacer(),
              _keypad(),
              const SizedBox(height: 14),
              TextButton(
                onPressed: widget.link.disconnect,
                child: const Text('Cancel',
                    style: TextStyle(color: MouselyTheme.textMuted)),
              ),
              const SizedBox(height: 10),
            ],
          ),
        ),
      ),
    );
  }

  Widget _keypad() => Column(
        children: [
          for (final row in const [
            ['1', '2', '3'],
            ['4', '5', '6'],
            ['7', '8', '9'],
            ['', '0', '<'],
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                children: [
                  for (final key in row)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 5),
                        child: key.isEmpty
                            ? const SizedBox(height: 60)
                            : _KeypadKey(
                                label: key,
                                onTap: () =>
                                    key == '<' ? _backspace() : _press(key),
                              ),
                      ),
                    ),
                ],
              ),
            ),
        ],
      );
}

class _KeypadKey extends StatefulWidget {
  const _KeypadKey({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  State<_KeypadKey> createState() => _KeypadKeyState();
}

class _KeypadKeyState extends State<_KeypadKey> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 80),
          height: 60,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color:
                _pressed ? MouselyTheme.surfaceHigh : MouselyTheme.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: MouselyTheme.border),
          ),
          child: widget.label == '<'
              ? const Icon(Icons.backspace_outlined,
                  size: 19, color: MouselyTheme.textSecondary)
              : Text(
                  widget.label,
                  style: const TextStyle(
                    color: MouselyTheme.textPrimary,
                    fontSize: 23,
                    fontWeight: FontWeight.w500,
                  ),
                ),
        ),
      );
}

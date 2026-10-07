import 'package:flutter/material.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../connection.dart';
import '../storage.dart';
import 'theme.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    required this.link,
    required this.storage,
    super.key,
  });

  final MouselyLink link;
  final Storage storage;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  AppSettings get settings => widget.storage.settings;

  void _update(VoidCallback change) {
    setState(change);
    widget.storage.saveSettings();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          backgroundColor: MouselyTheme.background,
          surfaceTintColor: Colors.transparent,
          title: const Text('Settings',
              style: TextStyle(
                color: MouselyTheme.textPrimary,
                fontSize: 18,
                fontWeight: FontWeight.w600,
              )),
          iconTheme: const IconThemeData(color: MouselyTheme.textSecondary),
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 32),
          children: [
            MouselyCard(
              label: 'Feel',
              child: Column(
                children: [
                  _sliderRow(
                    'Trackpad speed',
                    'How far the cursor travels per swipe',
                    settings.trackpadSensitivity,
                    0.3,
                    2.5,
                    (v) => _update(() => settings.trackpadSensitivity = v),
                  ),
                  const Divider(color: MouselyTheme.border, height: 26),
                  _switchRow(
                    'Haptics',
                    'A small buzz on clicks and slide changes',
                    settings.haptics,
                    (v) => _update(() => settings.haptics = v),
                  ),
                  const Divider(color: MouselyTheme.border, height: 26),
                  _switchRow(
                    'Tap to click',
                    'Tapping the pad clicks, as well as the buttons',
                    settings.tapToClick,
                    (v) => _update(() => settings.tapToClick = v),
                  ),
                  const Divider(color: MouselyTheme.border, height: 26),
                  _switchRow(
                    'Invert scrolling',
                    'Flip the direction two-finger scrolling moves',
                    settings.invertScroll,
                    (v) => _update(() => settings.invertScroll = v),
                  ),
                  const Divider(color: MouselyTheme.border, height: 26),
                  _switchRow(
                    'Keyboard on tap',
                    'Open the keyboard when you click a text field on the PC',
                    settings.autoKeyboard,
                    (v) => _update(() => settings.autoKeyboard = v),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            MouselyCard(
              label: 'Pointer',
              child: _sliderRow(
                'Pointer size',
                'How large the digital pointer appears on screen',
                settings.pointerSize,
                0.0,
                1.0,
                (v) => _update(() => settings.pointerSize = v),
              ),
            ),
            const SizedBox(height: 16),
            MouselyCard(
              label: 'Screen',
              child: _switchRow(
                'Keep screen awake',
                'Stops the phone locking mid-presentation',
                settings.keepScreenOn,
                (v) {
                  _update(() => settings.keepScreenOn = v);
                  WakelockPlus.toggle(enable: v);
                },
              ),
            ),
            const SizedBox(height: 16),
            MouselyCard(
              label: 'Connection',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (widget.link.currentHost != null) ...[
                    Text(
                      widget.link.currentHost!.hostName,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(
                      '${widget.link.currentHost!.lastAddress}'
                      ':${widget.link.currentHost!.port}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 14),
                  ],
                  Row(
                    children: [
                      Expanded(
                        child: MouselyButton(
                          icon: Icons.link_off,
                          label: 'Disconnect',
                          compact: true,
                          height: 48,
                          onPressed: () {
                            widget.link.disconnect();
                            Navigator.of(context).pop();
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: MouselyButton(
                          icon: Icons.delete_outline,
                          label: 'Forget PC',
                          compact: true,
                          height: 48,
                          accent: MouselyTheme.bad,
                          onPressed: _forgetHost,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 22),
            Center(
              child: Text(
                'Mousely for Android · v1.0.0',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
      );

  Future<void> _forgetHost() async {
    final host = widget.link.currentHost;
    if (host == null) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: MouselyTheme.surface,
        title: Text('Forget ${host.hostName}?',
            style: const TextStyle(
                color: MouselyTheme.textPrimary, fontSize: 17)),
        content: const Text(
          'You will need to enter the PIN again next time you connect.',
          style: TextStyle(color: MouselyTheme.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Forget',
                style: TextStyle(color: MouselyTheme.bad)),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    await widget.storage.forgetHost(host.hostId);
    await widget.link.disconnect();
    if (mounted) Navigator.of(context).pop();
  }

  Widget _switchRow(
    String title,
    String subtitle,
    bool value,
    ValueChanged<bool> onChanged,
  ) =>
      Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 2),
                Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
          Switch(value: value, onChanged: onChanged),
        ],
      );

  Widget _sliderRow(
    String title,
    String subtitle,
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
                child: Text(title,
                    style: Theme.of(context).textTheme.titleMedium),
              ),
              Text(value.toStringAsFixed(2),
                  style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
          Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
          Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            onChanged: onChanged,
          ),
        ],
      );
}

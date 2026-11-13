import 'package:flutter/material.dart';
import 'package:mousely_protocol/mousely_protocol.dart' as proto;
import 'package:mousely_ui/mousely_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../connection.dart';
import '../gestures/gesture_engine.dart';
import '../storage.dart';
import '../version.dart';
import 'gesture_guide.dart';

/// Everything the user can tune, grouped the way people think about it:
/// how the pointer feels, what gestures do, feedback, and the connection.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    required this.link,
    required this.storage,
    required this.onChanged,
    super.key,
  });

  final MouselyLink link;
  final Storage storage;

  /// Called after every change, so the live trackpad and the PC pick it up.
  final VoidCallback onChanged;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _save = MDebouncer();

  AppSettings get settings => widget.storage.settings;

  @override
  void dispose() {
    _save.dispose();
    // Whatever is pending is written on the way out.
    widget.storage.saveSettings();
    super.dispose();
  }

  void _update(VoidCallback change) {
    setState(change);
    widget.onChanged();
    _save(widget.storage.saveSettings);
  }

  static String _times(double v) => '${v.toStringAsFixed(1)}×';

  static String _accel(double v) => v < 0.05
      ? 'Off'
      : v < 0.3
      ? 'Gentle'
      : v < 0.7
      ? 'Medium'
      : 'Strong';

  static const _swipeActions = <MChoice<proto.GestureAction?>>[
    MChoice(proto.GestureAction.taskView, 'Task view'),
    MChoice(proto.GestureAction.showDesktop, 'Show desktop'),
    MChoice(proto.GestureAction.notifications, 'Notifications'),
    MChoice(proto.GestureAction.quickSettings, 'Quick settings'),
    MChoice(proto.GestureAction.maximize, 'Maximise window'),
    MChoice(proto.GestureAction.minimize, 'Minimise window'),
    MChoice(proto.GestureAction.playPause, 'Play / pause'),
    MChoice(null, 'Nothing'),
  ];

  static final _horizontal = [
    for (final h in HorizontalSwipe.values) MChoice(h, h.label),
  ];

  @override
  Widget build(BuildContext context) {
    final host = widget.link.currentHost;

    return Scaffold(
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            pinned: true,
            toolbarHeight: 64,
            backgroundColor: MColors.background,
            surfaceTintColor: Colors.transparent,
            title: Text('SETTINGS', style: MType.headline),
            bottom: const PreferredSize(
              preferredSize: Size.fromHeight(1),
              child: Divider(),
            ),
          ),
          const SliverToBoxAdapter(child: SizedBox(height: MSpace.lg)),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              MSpace.lg,
              0,
              MSpace.lg,
              MSpace.huge,
            ),
            sliver: SliverList.list(
              children: [
                // ---------------------------------------------------------------
                MCard(
                  label: 'Feel',
                  children: [
                    MSliderTile(
                      title: 'Pointer speed',
                      value: settings.pointerSpeed,
                      min: 0.3,
                      max: 3,
                      format: _times,
                      onChanged: (v) =>
                          _update(() => settings.pointerSpeed = v),
                    ),
                    MSliderTile(
                      title: 'Acceleration',
                      subtitle: 'Fast flicks travel further than slow moves',
                      value: settings.acceleration,
                      min: 0,
                      max: 1.2,
                      format: _accel,
                      onChanged: (v) =>
                          _update(() => settings.acceleration = v),
                    ),
                    MSliderTile(
                      title: 'Scroll speed',
                      value: settings.scrollSpeed,
                      min: 0.3,
                      max: 3,
                      format: _times,
                      onChanged: (v) => _update(() => settings.scrollSpeed = v),
                    ),
                    MSwitchTile(
                      title: 'Natural scrolling',
                      subtitle:
                          'Content follows your fingers, like on the phone',
                      value: settings.naturalScrolling,
                      onChanged: (v) =>
                          _update(() => settings.naturalScrolling = v),
                    ),
                    MSwitchTile(
                      title: 'Momentum',
                      subtitle: 'A quick flick keeps scrolling; touch to stop',
                      value: settings.momentum,
                      onChanged: (v) => _update(() => settings.momentum = v),
                    ),
                  ],
                ),
                const SizedBox(height: MSpace.xxl),

                // ---------------------------------------------------------------
                MCard(
                  label: 'Tapping and dragging',
                  children: [
                    MSwitchTile(
                      title: 'Tap to click',
                      subtitle: 'One finger left, two right, three middle',
                      value: settings.tapToClick,
                      onChanged: (v) => _update(() => settings.tapToClick = v),
                    ),
                    MChoiceTile<TapSpeed>(
                      title: 'Tap speed',
                      value: settings.tapSpeed,
                      choices: [
                        for (final t in TapSpeed.values) MChoice(t, t.label),
                      ],
                      onChanged: (v) => _update(() => settings.tapSpeed = v),
                    ),
                    MSwitchTile(
                      title: 'Hold to drag',
                      subtitle: 'Rest a finger, then move it to drag',
                      value: settings.longPressDrag,
                      onChanged: (v) =>
                          _update(() => settings.longPressDrag = v),
                    ),
                    MSwitchTile(
                      title: 'Drag lock',
                      subtitle: 'Lift mid-drag without dropping; tap to drop',
                      value: settings.dragLock,
                      onChanged: (v) => _update(() => settings.dragLock = v),
                    ),
                    MSwitchTile(
                      title: 'Three-finger drag',
                      subtitle: 'Three fingers drag instead of switching apps',
                      value: settings.threeFingerDrag,
                      onChanged: (v) =>
                          _update(() => settings.threeFingerDrag = v),
                    ),
                    MChoiceTile<PalmRejection>(
                      title: 'Palm rejection',
                      subtitle: 'Ignore resting palms and thumbs',
                      value: settings.palmRejection,
                      choices: [
                        for (final p in PalmRejection.values)
                          MChoice(p, p.label),
                      ],
                      onChanged: (v) =>
                          _update(() => settings.palmRejection = v),
                    ),
                  ],
                ),
                const SizedBox(height: MSpace.xxl),

                // ---------------------------------------------------------------
                MCard(
                  label: 'Three fingers',
                  children: [
                    MChoiceTile<HorizontalSwipe>(
                      title: 'Swipe left or right',
                      value: settings.threeHorizontal,
                      choices: _horizontal,
                      onChanged: (v) =>
                          _update(() => settings.threeHorizontal = v),
                    ),
                    MChoiceTile<proto.GestureAction?>(
                      title: 'Swipe up',
                      value: settings.threeUp,
                      choices: _swipeActions,
                      onChanged: (v) => _update(() => settings.threeUp = v),
                    ),
                    MChoiceTile<proto.GestureAction?>(
                      title: 'Swipe down',
                      value: settings.threeDown,
                      choices: _swipeActions,
                      onChanged: (v) => _update(() => settings.threeDown = v),
                    ),
                  ],
                ),
                const SizedBox(height: MSpace.xxl),
                MCard(
                  label: 'Four fingers',
                  children: [
                    MChoiceTile<HorizontalSwipe>(
                      title: 'Swipe left or right',
                      value: settings.fourHorizontal,
                      choices: _horizontal,
                      onChanged: (v) =>
                          _update(() => settings.fourHorizontal = v),
                    ),
                    MChoiceTile<proto.GestureAction?>(
                      title: 'Swipe up',
                      value: settings.fourUp,
                      choices: _swipeActions,
                      onChanged: (v) => _update(() => settings.fourUp = v),
                    ),
                    MChoiceTile<proto.GestureAction?>(
                      title: 'Swipe down',
                      value: settings.fourDown,
                      choices: _swipeActions,
                      onChanged: (v) => _update(() => settings.fourDown = v),
                    ),
                    MChoiceTile<proto.GestureAction?>(
                      title: 'Tap',
                      value: settings.fourTap,
                      choices: _swipeActions,
                      onChanged: (v) => _update(() => settings.fourTap = v),
                    ),
                  ],
                ),
                const SizedBox(height: MSpace.xxl),
                MCard(
                  children: [
                    MSwitchTile(
                      title: 'Edge swipe for back and forward',
                      subtitle: 'Two fingers from the left or right edge',
                      value: settings.edgeSwipe,
                      onChanged: (v) => _update(() => settings.edgeSwipe = v),
                    ),
                    MTile(
                      title: 'Gesture guide',
                      subtitle: 'See every gesture in motion',
                      icon: Icons.gesture_sharp,
                      iconColor: MColors.accent,
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const GestureGuideScreen(),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: MSpace.xxl),

                // ---------------------------------------------------------------
                MCard(
                  label: 'Feedback and screen',
                  children: [
                    MSwitchTile(
                      title: 'Haptics',
                      subtitle:
                          'A light tick on clicks, swipes and slide changes',
                      value: settings.haptics,
                      onChanged: (v) => _update(() => settings.haptics = v),
                    ),
                    MSwitchTile(
                      title: 'Keyboard on text fields',
                      subtitle: 'Open the keyboard when you click a text box',
                      value: settings.autoKeyboard,
                      onChanged: (v) =>
                          _update(() => settings.autoKeyboard = v),
                    ),
                    MSwitchTile(
                      title: 'Keep screen awake',
                      subtitle: 'Stops the phone locking mid-presentation',
                      value: settings.keepScreenOn,
                      onChanged: (v) {
                        _update(() => settings.keepScreenOn = v);
                        WakelockPlus.toggle(enable: v);
                      },
                    ),
                    MSliderTile(
                      title: 'On-screen pointer size',
                      value: settings.pointerSize,
                      min: 0,
                      max: 1,
                      format: (v) => v < 0.34
                          ? 'Small'
                          : v < 0.67
                          ? 'Medium'
                          : 'Large',
                      onChanged: (v) => _update(() => settings.pointerSize = v),
                    ),
                  ],
                ),
                const SizedBox(height: MSpace.xxl),

                // ---------------------------------------------------------------
                if (host != null) ...[
                  MCard(
                    label: 'Connection',
                    children: [
                      MTile(
                        title: host.hostName,
                        subtitle:
                            '${host.lastAddress} · encrypted, '
                            'identity verified',
                        icon: Icons.verified_user_sharp,
                        iconColor: MColors.good,
                      ),
                      MTile(
                        title: 'Disconnect',
                        icon: Icons.link_off_sharp,
                        onTap: () {
                          widget.link.disconnect();
                          Navigator.of(context).pop();
                        },
                      ),
                      MTile(
                        title: 'Forget this PC',
                        subtitle: 'You will need to pair again',
                        icon: Icons.delete_outline_sharp,
                        destructive: true,
                        onTap: _forgetHost,
                      ),
                    ],
                  ),
                  const SizedBox(height: MSpace.xxl),
                ],
                Center(
                  child: Text('Mousely $appVersion', style: MType.caption),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _forgetHost() async {
    final host = widget.link.currentHost;
    if (host == null) return;
    final confirmed = await showMConfirm(
      context,
      title: 'Forget ${host.hostName}?',
      message:
          'This phone will no longer connect to it until you pair again. '
          'You can also remove it on the PC, under Paired phones.',
      confirmLabel: 'Forget',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    await widget.storage.forgetHost(host.hostId);
    await widget.link.disconnect();
    if (mounted) Navigator.of(context).pop();
  }
}

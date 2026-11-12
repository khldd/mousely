import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mousely_protocol/mousely_protocol.dart' as proto;
import 'package:mousely_ui/mousely_ui.dart';

import '../connection.dart';
import '../gestures/gesture_engine.dart';
import '../storage.dart';

/// Presentation controls: the half of Mousely you use standing up.
///
/// Sized to be found by thumb while looking at the room rather than the
/// phone. Back and Next take the largest share of the screen; a running
/// clock tells you how long you have been talking.
class PresentationPanel extends StatefulWidget {
  const PresentationPanel({
    required this.link,
    required this.settings,
    required this.onSettingsChanged,
    super.key,
  });

  final MouselyLink link;
  final AppSettings settings;
  final Future<void> Function() onSettingsChanged;

  @override
  State<PresentationPanel> createState() => _PresentationPanelState();
}

class _PresentationPanelState extends State<PresentationPanel> {
  /// Local echo of the volume slider so dragging feels immediate rather than
  /// waiting for the PC to confirm each step.
  double? _volumeOverride;
  Timer? _volumeSettle;

  bool _blackActive = false;
  bool _whiteActive = false;

  /// When the show was started from here, for the talk clock.
  DateTime? _showStartedAt;
  Timer? _clock;

  MouselyLink get link => widget.link;
  AppSettings get settings => widget.settings;

  @override
  void initState() {
    super.initState();
    link.addListener(_refresh);
  }

  @override
  void dispose() {
    link.removeListener(_refresh);
    _volumeSettle?.cancel();
    _clock?.cancel();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  void _haptic([bool strong = false]) {
    if (!settings.haptics) return;
    strong ? HapticFeedback.mediumImpact() : HapticFeedback.lightImpact();
  }

  proto.PointerStyle get _pointerStyle => switch (settings.pointerStyle) {
        'spot' => proto.PointerStyle.spotlight,
        'ring' => proto.PointerStyle.ring,
        _ => proto.PointerStyle.dot,
      };

  void _togglePointer() {
    link.pointer(
      visible: !link.hostState.pointerVisible,
      style: _pointerStyle,
      size: settings.pointerSize,
    );
    _haptic(true);
  }

  void _startShow() {
    link.slide(proto.SlideAction.start);
    _haptic(true);
    setState(() => _showStartedAt = DateTime.now());
    _clock?.cancel();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) => _refresh());
  }

  void _endShow() {
    link.slide(proto.SlideAction.end);
    _haptic(true);
    _clock?.cancel();
    setState(() {
      _showStartedAt = null;
      _blackActive = false;
      _whiteActive = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = link.hostState;
    final volume = _volumeOverride ?? state.volume;

    return ListView(
      padding: const EdgeInsets.fromLTRB(MSpace.lg, 0, MSpace.lg, MSpace.xxl),
      children: [
        _showBar(),
        const SizedBox(height: MSpace.md),
        _slideControls(),
        const SizedBox(height: MSpace.md),
        AnimatedSize(
          duration: MMotion.medium,
          curve: MMotion.standard,
          child: state.pointerVisible
              ? Padding(
                  padding: const EdgeInsets.only(bottom: MSpace.md),
                  child: _AimPad(
                    link: link,
                    settings: settings,
                    onStyle: (style) async {
                      setState(() => settings.pointerStyle = style);
                      await widget.onSettingsChanged();
                      link.pointer(
                        visible: true,
                        style: _pointerStyle,
                        size: settings.pointerSize,
                      );
                    },
                  ),
                )
              : const SizedBox(width: double.infinity),
        ),
        _toggles(state),
        const SizedBox(height: MSpace.md),
        _volumeCard(volume, state.muted),
        const SizedBox(height: MSpace.md),
        _mediaRow(),
      ],
    );
  }

  // -------------------------------------------------------------------------

  Widget _showBar() {
    final started = _showStartedAt;
    final elapsed =
        started == null ? null : DateTime.now().difference(started);
    String two(int n) => n.toString().padLeft(2, '0');

    return Row(
      children: [
        Expanded(
          child: MButton(
            label: started == null ? 'Start show' : 'Restart',
            icon: Icons.play_arrow_rounded,
            height: 48,
            onPressed: _startShow,
          ),
        ),
        const SizedBox(width: MSpace.sm),
        Expanded(
          child: MButton(
            label: 'End show',
            icon: Icons.stop_rounded,
            height: 48,
            onPressed: _endShow,
          ),
        ),
        AnimatedSize(
          duration: MMotion.medium,
          child: elapsed == null
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.only(left: MSpace.md),
                  child: Semantics(
                    label: 'Talking for ${elapsed.inMinutes} minutes',
                    child: Text(
                      '${elapsed.inHours > 0 ? '${elapsed.inHours}:' : ''}'
                      '${two(elapsed.inMinutes % 60)}:'
                      '${two(elapsed.inSeconds % 60)}',
                      style: MType.numeric.copyWith(
                        fontSize: 18,
                        color: MColors.textPrimary,
                      ),
                    ),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _slideControls() => SizedBox(
        height: 176,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: _SlideButton(
                icon: Icons.chevron_left_rounded,
                label: 'Back',
                onPressed: () {
                  link.slide(proto.SlideAction.previous);
                  _haptic();
                },
              ),
            ),
            const SizedBox(width: MSpace.md),
            Expanded(
              flex: 2,
              child: _SlideButton(
                icon: Icons.chevron_right_rounded,
                label: 'Next',
                primary: true,
                onPressed: () {
                  link.slide(proto.SlideAction.next);
                  _haptic();
                },
              ),
            ),
          ],
        ),
      );

  Widget _toggles(proto.HostState state) => Row(
        children: [
          Expanded(
            child: _Toggle(
              icon: Icons.gps_fixed_rounded,
              label: 'Pointer',
              active: state.pointerVisible,
              tint: MColors.laser,
              onTap: _togglePointer,
            ),
          ),
          const SizedBox(width: MSpace.sm),
          Expanded(
            child: _Toggle(
              icon: Icons.dark_mode_rounded,
              label: 'Black',
              active: _blackActive,
              onTap: () {
                link.slide(proto.SlideAction.blackScreen);
                setState(() {
                  _blackActive = !_blackActive;
                  _whiteActive = false;
                });
                _haptic(true);
              },
            ),
          ),
          const SizedBox(width: MSpace.sm),
          Expanded(
            child: _Toggle(
              icon: Icons.light_mode_rounded,
              label: 'White',
              active: _whiteActive,
              onTap: () {
                link.slide(proto.SlideAction.whiteScreen);
                setState(() {
                  _whiteActive = !_whiteActive;
                  _blackActive = false;
                });
                _haptic(true);
              },
            ),
          ),
          const SizedBox(width: MSpace.sm),
          Expanded(
            child: _Toggle(
              icon: state.dndEnabled
                  ? Icons.notifications_off_rounded
                  : Icons.notifications_none_rounded,
              label: 'Quiet',
              active: state.dndEnabled,
              tint: MColors.warn,
              onTap: () {
                link.dnd(enabled: !state.dndEnabled);
                _haptic(true);
              },
            ),
          ),
        ],
      );

  Widget _volumeCard(double volume, bool muted) => MCard(
        padding: const EdgeInsets.fromLTRB(
            MSpace.md, MSpace.sm, MSpace.lg, MSpace.sm),
        child: Row(
          children: [
            MPressable(
              semanticLabel: muted ? 'Unmute' : 'Mute',
              onTap: () {
                link.volume(proto.VolumeAction.toggleMute);
                _haptic();
              },
              child: MIconTile(
                muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                color: muted ? MColors.bad : MColors.textSecondary,
                size: 44,
              ),
            ),
            Expanded(
              child: Slider(
                value: volume.clamp(0.0, 1.0),
                semanticFormatterCallback: (v) => 'Volume ${(v * 100).round()}',
                onChanged: (v) {
                  setState(() => _volumeOverride = v);
                  link.setVolumeLevel(v);
                  // Hand control back to the PC shortly after the finger
                  // lifts, so the slider tracks reality again.
                  _volumeSettle?.cancel();
                  _volumeSettle = Timer(const Duration(milliseconds: 700), () {
                    if (mounted) setState(() => _volumeOverride = null);
                  });
                },
              ),
            ),
            SizedBox(
              width: 34,
              child: Text(
                '${(volume * 100).round()}',
                textAlign: TextAlign.right,
                style: MType.numeric,
              ),
            ),
          ],
        ),
      );

  Widget _mediaRow() {
    Widget media(IconData icon, String label, proto.MediaAction action) =>
        Expanded(
          child: MPressable(
            semanticLabel: label,
            onTap: () {
              link.media(action);
              _haptic();
            },
            child: Container(
              height: 52,
              alignment: Alignment.center,
              decoration: const BoxDecoration(
                color: MColors.surface,
                borderRadius: MRadius.medium,
                border: Border.fromBorderSide(BorderSide(color: MColors.border)),
              ),
              child: Icon(icon, color: MColors.textSecondary),
            ),
          ),
        );

    return Row(
      children: [
        media(Icons.skip_previous_rounded, 'Previous track',
            proto.MediaAction.previous),
        const SizedBox(width: MSpace.sm),
        media(Icons.play_arrow_rounded, 'Play or pause',
            proto.MediaAction.playPause),
        const SizedBox(width: MSpace.sm),
        media(Icons.skip_next_rounded, 'Next track', proto.MediaAction.next),
      ],
    );
  }
}

/// While the on-screen pointer is shown, this pad steers it. It uses the same
/// gesture engine as the trackpad, limited to pointing, so it feels the same
/// and two fingers do not move it twice as far.
class _AimPad extends StatefulWidget {
  const _AimPad({
    required this.link,
    required this.settings,
    required this.onStyle,
  });

  final MouselyLink link;
  final AppSettings settings;
  final ValueChanged<String> onStyle;

  @override
  State<_AimPad> createState() => _AimPadState();
}

class _AimPadState extends State<_AimPad> implements GestureSink {
  late final GestureEngine _engine = GestureEngine(
    sink: this,
    config: GestureConfig(
      pointerOnly: true,
      pointerSpeed: widget.settings.pointerSpeed,
    ),
  );

  @override
  void dispose() {
    _engine.reset();
    super.dispose();
  }

  @override
  void move(double dx, double dy, Duration at) =>
      widget.link.move(dx, dy, at: at);

  @override
  void scroll(double dx, double dy, Duration at) {}

  @override
  void click(proto.MouseButton button) {}

  @override
  void button(proto.MouseButton button, {required bool pressed}) {}

  @override
  void zoom(double notches) {}

  @override
  void action(proto.GestureAction action) {}

  @override
  void feedback(GestureFeedback feedback) {}

  static const _styles = [
    MChoice('dot', 'Dot', icon: Icons.circle),
    MChoice('ring', 'Ring', icon: Icons.radio_button_unchecked),
    MChoice('spot', 'Spotlight', icon: Icons.highlight_rounded),
  ];

  @override
  Widget build(BuildContext context) => MCard(
        padding: EdgeInsets.zero,
        child: SizedBox(
          height: 170,
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (e) =>
                _engine.down(e.pointer, e.localPosition, e.timeStamp),
            onPointerMove: (e) =>
                _engine.move(e.pointer, e.localPosition, e.timeStamp),
            onPointerUp: (e) => _engine.up(e.pointer, e.timeStamp),
            onPointerCancel: (e) => _engine.cancel(e.pointer),
            child: Stack(
              children: [
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.gps_fixed_rounded,
                          color: MColors.laser.withValues(alpha: 0.7),
                          size: 28),
                      const SizedBox(height: MSpace.sm),
                      const Text('Drag to aim', style: MType.caption),
                    ],
                  ),
                ),
                Positioned(
                  left: MSpace.sm,
                  right: MSpace.sm,
                  bottom: MSpace.sm,
                  child: MSegmented<String>(
                    value: widget.settings.pointerStyle,
                    height: 38,
                    segments: _styles,
                    onChanged: widget.onStyle,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}

/// The oversized back/next controls.
class _SlideButton extends StatelessWidget {
  const _SlideButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.primary = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final bool primary;

  @override
  Widget build(BuildContext context) => MPressable(
        onTap: onPressed,
        haptic: false,
        pressedScale: 0.96,
        semanticLabel: '$label slide',
        child: Container(
          decoration: BoxDecoration(
            gradient: primary ? MColors.brandGradient : null,
            color: primary ? null : MColors.surface,
            borderRadius: MRadius.extraLarge,
            border: primary ? null : Border.all(color: MColors.border),
            boxShadow: primary ? MElevation.glow(MColors.accent) : null,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon,
                  size: primary ? 60 : 46,
                  color: primary ? Colors.white : MColors.textSecondary),
              Text(
                label,
                style: MType.button.copyWith(
                  color: primary ? Colors.white : MColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      );
}

class _Toggle extends StatelessWidget {
  const _Toggle({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
    this.tint = MColors.accent,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;
  final Color tint;

  @override
  Widget build(BuildContext context) => Semantics(
        toggled: active,
        child: MPressable(
          onTap: onTap,
          haptic: false,
          semanticLabel: label,
          child: AnimatedContainer(
            duration: MMotion.fast,
            // Grows with the system text size instead of clipping the label.
            constraints: const BoxConstraints(minHeight: 72),
            padding: const EdgeInsets.symmetric(
                vertical: MSpace.sm, horizontal: MSpace.xs),
            decoration: BoxDecoration(
              color: active ? tint.withValues(alpha: 0.16) : MColors.surface,
              borderRadius: MRadius.large,
              border: Border.all(
                color: active ? tint.withValues(alpha: 0.6) : MColors.border,
                width: active ? 1.5 : 1,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon,
                    size: 22, color: active ? tint : MColors.textSecondary),
                const SizedBox(height: MSpace.xs),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MType.caption.copyWith(
                    color: active ? tint : MColors.textSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mousely_protocol/mousely_protocol.dart' as proto;

import '../connection.dart';
import '../storage.dart';
import 'theme.dart';

/// Presentation controls: the half of Mousely you use standing up.
///
/// Everything here is sized to be found by thumb while looking at the room
/// rather than the phone, and the two controls that matter — back and forward —
/// take the largest share of the screen.
class PresentationPanel extends StatefulWidget {
  const PresentationPanel({
    required this.link,
    required this.settings,
    required this.onSettingsChanged,
    super.key,
  });

  final MouselyLink link;
  final AppSettings settings;
  final VoidCallback onSettingsChanged;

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

  MouselyLink get link => widget.link;
  AppSettings get settings => widget.settings;

  @override
  void dispose() {
    _volumeSettle?.cancel();
    super.dispose();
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
    final next = !link.hostState.pointerVisible;
    link.pointer(
      visible: next,
      style: _pointerStyle,
      size: settings.pointerSize,
    );
    _haptic(true);
  }

  @override
  Widget build(BuildContext context) {
    final state = link.hostState;
    final volume = _volumeOverride ?? state.volume;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        _slideControls(context),
        const SizedBox(height: 14),
        if (state.pointerVisible) ...[
          _pointerPad(context),
          const SizedBox(height: 14),
        ],
        _toggleGrid(context, state),
        const SizedBox(height: 14),
        _volumeCard(context, volume, state.muted),
        const SizedBox(height: 14),
        _showControls(context),
      ],
    );
  }

  // -------------------------------------------------------------------------

  Widget _slideControls(BuildContext context) => SizedBox(
        height: 168,
        child: Row(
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
            const SizedBox(width: 12),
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

  /// While the digital pointer is on, this pad steers it. The dot follows the
  /// desktop cursor, so ordinary relative movement is all the PC needs.
  Widget _pointerPad(BuildContext context) => MouselyCard(
        label: 'Pointer',
        padding: EdgeInsets.zero,
        child: SizedBox(
          height: 150,
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerMove: (event) => link.move(
              event.delta.dx * settings.trackpadSensitivity,
              event.delta.dy * settings.trackpadSensitivity,
            ),
            child: Stack(
              children: [
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.gps_fixed,
                        color: MouselyTheme.laser.withValues(alpha: 0.65),
                        size: 26,
                      ),
                      const SizedBox(height: 8),
                      Text('Drag to aim',
                          style: Theme.of(context).textTheme.bodySmall),
                    ],
                  ),
                ),
                Positioned(
                  right: 10,
                  top: 10,
                  child: _StyleSwitcher(
                    current: settings.pointerStyle,
                    onChanged: (style) {
                      setState(() => settings.pointerStyle = style);
                      widget.onSettingsChanged();
                      link.pointer(
                        visible: true,
                        style: _pointerStyle,
                        size: settings.pointerSize,
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      );

  Widget _toggleGrid(BuildContext context, proto.HostState state) => Row(
        children: [
          Expanded(
            child: MouselyButton(
              icon: Icons.gps_fixed,
              label: 'Pointer',
              active: state.pointerVisible,
              accent: MouselyTheme.laser,
              onPressed: _togglePointer,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: MouselyButton(
              icon: Icons.dark_mode_outlined,
              label: 'Black',
              active: _blackActive,
              onPressed: () {
                link.slide(proto.SlideAction.blackScreen);
                setState(() {
                  _blackActive = !_blackActive;
                  _whiteActive = false;
                });
                _haptic(true);
              },
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: MouselyButton(
              icon: Icons.light_mode_outlined,
              label: 'White',
              active: _whiteActive,
              onPressed: () {
                link.slide(proto.SlideAction.whiteScreen);
                setState(() {
                  _whiteActive = !_whiteActive;
                  _blackActive = false;
                });
                _haptic(true);
              },
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: MouselyButton(
              icon: state.dndEnabled
                  ? Icons.notifications_off
                  : Icons.notifications_none,
              label: 'Quiet',
              active: state.dndEnabled,
              accent: MouselyTheme.warn,
              onPressed: () {
                link.dnd(enabled: !state.dndEnabled);
                _haptic(true);
              },
            ),
          ),
        ],
      );

  Widget _volumeCard(BuildContext context, double volume, bool muted) =>
      MouselyCard(
        label: 'Volume',
        child: Row(
          children: [
            GestureDetector(
              onTap: () {
                link.volume(proto.VolumeAction.toggleMute);
                _haptic();
              },
              child: Container(
                width: 46,
                height: 46,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: muted
                      ? MouselyTheme.bad.withValues(alpha: 0.16)
                      : MouselyTheme.surfaceHigh,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  muted ? Icons.volume_off : Icons.volume_up,
                  size: 20,
                  color:
                      muted ? MouselyTheme.bad : MouselyTheme.textSecondary,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Slider(
                value: volume.clamp(0.0, 1.0),
                onChanged: (v) {
                  setState(() => _volumeOverride = v);
                  link.volume(proto.VolumeAction.set, level: v);

                  // Hand control back to the PC shortly after the finger lifts,
                  // so the slider tracks reality again.
                  _volumeSettle?.cancel();
                  _volumeSettle = Timer(
                    const Duration(milliseconds: 700),
                    () {
                      if (mounted) setState(() => _volumeOverride = null);
                    },
                  );
                },
              ),
            ),
            SizedBox(
              width: 40,
              child: Text(
                '${(volume * 100).round()}',
                textAlign: TextAlign.right,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
          ],
        ),
      );

  Widget _showControls(BuildContext context) => Row(
        children: [
          Expanded(
            child: MouselyButton(
              icon: Icons.play_arrow_rounded,
              label: 'Start show',
              compact: true,
              height: 52,
              onPressed: () {
                link.slide(proto.SlideAction.start);
                _haptic(true);
              },
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: MouselyButton(
              icon: Icons.stop_rounded,
              label: 'End show',
              compact: true,
              height: 52,
              onPressed: () {
                link.slide(proto.SlideAction.end);
                setState(() {
                  _blackActive = false;
                  _whiteActive = false;
                });
                _haptic(true);
              },
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: MouselyButton(
              icon: Icons.play_circle_outline,
              label: 'Media',
              compact: true,
              height: 52,
              onPressed: () {
                link.media(proto.MediaAction.playPause);
                _haptic();
              },
            ),
          ),
        ],
      );
}

/// The oversized back/next controls.
class _SlideButton extends StatefulWidget {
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
  State<_SlideButton> createState() => _SlideButtonState();
}

class _SlideButtonState extends State<_SlideButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onTap: widget.onPressed,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 90),
          decoration: BoxDecoration(
            gradient: widget.primary
                ? LinearGradient(
                    colors: _pressed
                        ? [const Color(0xFF5478F0), const Color(0xFF3F5BC4)]
                        : [const Color(0xFF6C8CFF), const Color(0xFF4C68D8)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  )
                : null,
            color: widget.primary
                ? null
                : _pressed
                    ? MouselyTheme.surfaceHigh
                    : MouselyTheme.surface,
            borderRadius: BorderRadius.circular(20),
            border: widget.primary
                ? null
                : Border.all(color: MouselyTheme.border),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                widget.icon,
                size: widget.primary ? 54 : 44,
                color: widget.primary
                    ? Colors.white
                    : MouselyTheme.textSecondary,
              ),
              const SizedBox(height: 2),
              Text(
                widget.label,
                style: TextStyle(
                  color: widget.primary
                      ? Colors.white
                      : MouselyTheme.textSecondary,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      );
}

/// Cycles the pointer between its three looks.
class _StyleSwitcher extends StatelessWidget {
  const _StyleSwitcher({required this.current, required this.onChanged});

  final String current;
  final ValueChanged<String> onChanged;

  static const _order = ['dot', 'ring', 'spot'];
  static const _icons = {
    'dot': Icons.circle,
    'ring': Icons.radio_button_unchecked,
    'spot': Icons.highlight,
  };

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: () {
          final next = _order[(_order.indexOf(current) + 1) % _order.length];
          onChanged(next);
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: MouselyTheme.surfaceHigh,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: MouselyTheme.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(_icons[current], size: 13, color: MouselyTheme.laser),
              const SizedBox(width: 6),
              Text(
                switch (current) {
                  'ring' => 'Ring',
                  'spot' => 'Spotlight',
                  _ => 'Dot',
                },
                style: const TextStyle(
                  color: MouselyTheme.textSecondary,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      );
}

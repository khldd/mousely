import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'tokens.dart';

/// Wraps anything tappable with a quick press-in scale, an optional haptic
/// tick and the right semantics. Every custom control in the app is built on
/// this, so they all respond to touch the same way.
class MPressable extends StatefulWidget {
  const MPressable({
    required this.child,
    required this.onTap,
    this.onLongPress,
    this.semanticLabel,
    this.haptic = true,
    this.pressedScale = 0.97,
    this.enabled = true,
    super.key,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final String? semanticLabel;
  final bool haptic;
  final double pressedScale;
  final bool enabled;

  @override
  State<MPressable> createState() => _MPressableState();
}

class _MPressableState extends State<MPressable> {
  bool _pressed = false;

  bool get _active => widget.enabled && widget.onTap != null;

  void _set(bool value) {
    if (_pressed != value && mounted) setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    enabled: _active,
    label: widget.semanticLabel,
    // A labelled control speaks for itself rather than also reading out
    // the text inside it.
    excludeSemantics: widget.semanticLabel != null,
    onTap: _active ? widget.onTap : null,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: _active ? (_) => _set(true) : null,
      onTapUp: _active ? (_) => _set(false) : null,
      onTapCancel: () => _set(false),
      onLongPress: widget.onLongPress,
      onTap: _active
          ? () {
              if (widget.haptic) HapticFeedback.selectionClick();
              widget.onTap!();
            }
          : null,
      child: AnimatedScale(
        scale: _pressed ? widget.pressedScale : 1,
        duration: MMotion.fast,
        curve: MMotion.standard,
        child: AnimatedOpacity(
          opacity: widget.enabled ? 1 : 0.45,
          duration: MMotion.medium,
          child: widget.child,
        ),
      ),
    ),
  );
}

enum MButtonKind { primary, secondary, ghost, danger }

/// The app's button. Large by default: these get hit by a thumb, often
/// without looking.
class MButton extends StatelessWidget {
  const MButton({
    required this.label,
    required this.onPressed,
    this.icon,
    this.kind = MButtonKind.secondary,
    this.height = 52,
    this.busy = false,
    this.expand = true,
    super.key,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final MButtonKind kind;
  final double height;
  final bool busy;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final (
      Color fill,
      Gradient? gradient,
      Color fg,
      Color border,
    ) = switch (kind) {
      MButtonKind.primary => (
        MColors.accent,
        null,
        MColors.onAccent,
        MColors.accent,
      ),
      MButtonKind.secondary => (
        MColors.surface,
        null,
        MColors.textPrimary,
        MColors.border,
      ),
      MButtonKind.ghost => (
        Colors.transparent,
        null,
        MColors.textSecondary,
        Colors.transparent,
      ),
      MButtonKind.danger => (
        MColors.bad.withValues(alpha: 0.12),
        null,
        MColors.bad,
        MColors.bad.withValues(alpha: 0.35),
      ),
    };

    final content = Row(
      mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (busy)
          SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2, color: fg),
          )
        else if (icon != null)
          Icon(icon, size: 20, color: fg),
        if (busy || icon != null) const SizedBox(width: MSpace.sm),
        Flexible(
          child: Text(
            label.toUpperCase(),
            overflow: TextOverflow.ellipsis,
            style: MType.button.copyWith(color: fg),
          ),
        ),
      ],
    );

    return MPressable(
      onTap: busy ? null : onPressed,
      enabled: onPressed != null,
      semanticLabel: label,
      child: Container(
        height: height,
        padding: const EdgeInsets.symmetric(horizontal: MSpace.xl),
        decoration: BoxDecoration(
          color: fill,
          gradient: gradient,
          borderRadius: MRadius.medium,
          border: Border.all(color: border),
        ),
        child: content,
      ),
    );
  }
}

/// A small uppercase heading above a group.
class MSectionLabel extends StatelessWidget {
  const MSectionLabel(this.text, {this.trailing, super.key});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(
      MSpace.xs,
      MSpace.xs,
      MSpace.xs,
      MSpace.sm,
    ),
    child: Row(
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(text.toUpperCase(), style: MType.label),
          ),
        ),
        ?trailing,
      ],
    ),
  );
}

/// A grouped panel. Rows inside are separated by hairlines automatically when
/// given as [children].
class MCard extends StatelessWidget {
  const MCard({
    this.child,
    this.children,
    this.label,
    this.padding,
    this.highlight,
    super.key,
  }) : assert(child != null || children != null);

  final Widget? child;
  final List<Widget>? children;
  final String? label;
  final EdgeInsets? padding;

  /// Tints the border, for a card that needs attention.
  final Color? highlight;

  @override
  Widget build(BuildContext context) {
    final rows = children;
    final body = rows == null
        ? Padding(
            padding: padding ?? const EdgeInsets.all(MSpace.lg),
            child: child,
          )
        : Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < rows.length; i++) ...[
                if (i > 0)
                  const Divider(indent: MSpace.lg, endIndent: MSpace.lg),
                rows[i],
              ],
            ],
          );

    final box = DecoratedBox(
      decoration: BoxDecoration(
        color: MColors.surface,
        borderRadius: MRadius.large,
        border: Border.all(
          color: highlight?.withValues(alpha: 0.5) ?? MColors.border,
        ),
      ),
      child: ClipRRect(borderRadius: MRadius.large, child: body),
    );
    // Without a heading the card is just the box, so it can fill whatever
    // space its parent gives it (a grid cell, an Expanded).
    if (label == null) return box;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [MSectionLabel(label!), box],
    );
  }
}

/// A rounded square holding an icon, used to lead list rows.
class MIconTile extends StatelessWidget {
  const MIconTile(this.icon, {this.color, this.size = 36, super.key});

  final IconData icon;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final tint = color ?? MColors.textSecondary;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.12),
        borderRadius: MRadius.small,
      ),
      child: Icon(icon, size: size * 0.52, color: tint),
    );
  }
}

/// A settings-style row: optional leading icon, title, subtitle, trailing.
class MTile extends StatelessWidget {
  const MTile({
    required this.title,
    this.subtitle,
    this.icon,
    this.iconColor,
    this.trailing,
    this.onTap,
    this.destructive = false,
    super.key,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final Color? iconColor;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final row = Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: MSpace.lg,
        vertical: MSpace.md,
      ),
      child: Row(
        children: [
          if (icon != null) ...[
            MIconTile(
              icon!,
              color: destructive ? MColors.bad : iconColor,
              size: 34,
            ),
            const SizedBox(width: MSpace.md),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: MType.bodyStrong.copyWith(
                    color: destructive ? MColors.bad : null,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: MSpace.xxs),
                  Text(subtitle!, style: MType.caption),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: MSpace.md),
            trailing!,
          ] else if (onTap != null)
            const Icon(
              Icons.chevron_right_sharp,
              color: MColors.textMuted,
              size: 22,
            ),
        ],
      ),
    );

    if (onTap == null) return Semantics(container: true, child: row);
    return Material(
      type: MaterialType.transparency,
      child: InkWell(onTap: onTap, child: row),
    );
  }
}

class MSwitchTile extends StatelessWidget {
  const MSwitchTile({
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
    this.icon,
    super.key,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: MTile(
      title: title,
      subtitle: subtitle,
      icon: icon,
      onTap: () {
        HapticFeedback.selectionClick();
        onChanged(!value);
      },
      trailing: MToggle(value: value, onChanged: onChanged),
    ),
  );
}

/// A labelled slider with a human-readable value.
class MSliderTile extends StatefulWidget {
  const MSliderTile({
    required this.title,
    required this.value,
    required this.min,
    required this.max,
    required this.format,
    required this.onChanged,
    this.onChangeEnd,
    this.subtitle,
    this.divisions,
    super.key,
  });

  final String title;
  final String? subtitle;
  final double value;
  final double min;
  final double max;
  final int? divisions;
  final String Function(double value) format;
  final ValueChanged<double> onChanged;
  final ValueChanged<double>? onChangeEnd;

  @override
  State<MSliderTile> createState() => _MSliderTileState();
}

class _MSliderTileState extends State<MSliderTile> {
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(
      MSpace.lg,
      MSpace.md,
      MSpace.lg,
      MSpace.xs,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(widget.title, style: MType.bodyStrong)),
            Text(widget.format(widget.value), style: MType.numeric),
          ],
        ),
        if (widget.subtitle != null)
          Text(widget.subtitle!, style: MType.caption),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 18),
          ),
          child: Slider(
            value: widget.value.clamp(widget.min, widget.max),
            min: widget.min,
            max: widget.max,
            divisions: widget.divisions,
            semanticFormatterCallback: widget.format,
            onChanged: widget.onChanged,
            onChangeEnd: widget.onChangeEnd,
          ),
        ),
      ],
    ),
  );
}

/// One option in a [MChoiceTile] or [showMChoiceSheet].
class MChoice<T> {
  const MChoice(this.value, this.label, {this.subtitle, this.icon});

  final T value;
  final String label;
  final String? subtitle;
  final IconData? icon;
}

/// A row showing the current choice; tapping opens a sheet to change it.
class MChoiceTile<T> extends StatelessWidget {
  const MChoiceTile({
    required this.title,
    required this.value,
    required this.choices,
    required this.onChanged,
    this.icon,
    this.subtitle,
    super.key,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final T value;
  final List<MChoice<T>> choices;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final current = choices.where((c) => c.value == value).firstOrNull;
    return MTile(
      title: title,
      subtitle: subtitle,
      icon: icon,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 150),
            child: Text(
              current?.label ?? '',
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.end,
              style: MType.body.copyWith(color: MColors.accent),
            ),
          ),
          const Icon(
            Icons.unfold_more_sharp,
            size: 18,
            color: MColors.textMuted,
          ),
        ],
      ),
      onTap: () async {
        final picked = await showMChoiceSheet<T>(
          context,
          title: title,
          choices: choices,
          selected: value,
        );
        if (picked != null) onChanged(picked.value);
      },
    );
  }
}

/// A bottom sheet listing [choices]; returns the picked one.
Future<MChoice<T>?> showMChoiceSheet<T>(
  BuildContext context, {
  required String title,
  required List<MChoice<T>> choices,
  T? selected,
}) => showModalBottomSheet<MChoice<T>>(
  context: context,
  isScrollControlled: true,
  builder: (context) => SafeArea(
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.8,
      ),
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(0, 0, 0, MSpace.lg),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              MSpace.xl,
              0,
              MSpace.xl,
              MSpace.md,
            ),
            child: Text(title, style: MType.headline),
          ),
          for (final choice in choices)
            MTile(
              title: choice.label,
              subtitle: choice.subtitle,
              icon: choice.icon,
              iconColor: choice.value == selected ? MColors.accent : null,
              trailing: AnimatedOpacity(
                opacity: choice.value == selected ? 1 : 0,
                duration: MMotion.fast,
                child: const Icon(Icons.check_sharp, color: MColors.accent),
              ),
              onTap: () => Navigator.of(context).pop(choice),
            ),
        ],
      ),
    ),
  ),
);

/// A pill-shaped segmented control whose highlight slides between options.
class MSegmented<T> extends StatelessWidget {
  const MSegmented({
    required this.value,
    required this.segments,
    required this.onChanged,
    this.height = 44,
    super.key,
  });

  final T value;
  final List<MChoice<T>> segments;
  final ValueChanged<T> onChanged;
  final double height;

  @override
  Widget build(BuildContext context) {
    final index = segments.indexWhere((s) => s.value == value);
    return Container(
      height: height,
      padding: const EdgeInsets.all(MSpace.xxs),
      decoration: const BoxDecoration(
        color: MColors.surface,
        borderRadius: MRadius.small,
        border: Border.fromBorderSide(BorderSide(color: MColors.border)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth / segments.length;
          return Stack(
            children: [
              AnimatedPositioned(
                duration: MMotion.medium,
                curve: MMotion.emphasized,
                left: width * (index < 0 ? 0 : index),
                top: 0,
                bottom: 0,
                width: width,
                child: const DecoratedBox(
                  decoration: BoxDecoration(color: MColors.accent),
                ),
              ),
              Row(
                children: [
                  for (final segment in segments)
                    Expanded(
                      child: Semantics(
                        selected: segment.value == value,
                        button: true,
                        label: segment.label,
                        excludeSemantics: true,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () {
                            if (segment.value == value) return;
                            HapticFeedback.selectionClick();
                            onChanged(segment.value);
                          },
                          child: AnimatedDefaultTextStyle(
                            duration: MMotion.medium,
                            style: MType.button.copyWith(
                              fontSize: 12,
                              color: segment.value == value
                                  ? MColors.onAccent
                                  : MColors.textMuted,
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                if (segment.icon != null) ...[
                                  Icon(
                                    segment.icon,
                                    size: 18,
                                    color: segment.value == value
                                        ? MColors.onAccent
                                        : MColors.textMuted,
                                  ),
                                  const SizedBox(width: MSpace.sm - 2),
                                ],
                                Flexible(
                                  child: Text(
                                    segment.label.toUpperCase(),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// A coloured dot, optionally pulsing, with an optional label.
class MStatusDot extends StatefulWidget {
  const MStatusDot({
    required this.color,
    this.label,
    this.pulse = false,
    this.labelStyle,
    super.key,
  });

  final Color color;
  final String? label;
  final bool pulse;
  final TextStyle? labelStyle;

  @override
  State<MStatusDot> createState() => _MStatusDotState();
}

class _MStatusDotState extends State<MStatusDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void initState() {
    super.initState();
    if (widget.pulse) _controller.repeat();
  }

  @override
  void didUpdateWidget(MStatusDot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.pulse && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!widget.pulse && _controller.isAnimating) {
      _controller
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dot = SizedBox(
      width: 18,
      height: 18,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final t = _controller.value;
          return Stack(
            alignment: Alignment.center,
            children: [
              if (widget.pulse)
                Container(
                  width: 8 + 10 * t,
                  height: 8 + 10 * t,
                  decoration: BoxDecoration(
                    shape: BoxShape.rectangle,
                    color: widget.color.withValues(alpha: 0.35 * (1 - t)),
                  ),
                ),
              AnimatedContainer(
                duration: MMotion.medium,
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.rectangle,
                  color: widget.color,
                  boxShadow: [
                    BoxShadow(
                      color: widget.color.withValues(alpha: 0.6),
                      blurRadius: 8,
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
    if (widget.label == null) return dot;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        dot,
        const SizedBox(width: MSpace.xs + 2),
        Flexible(
          child: Text(
            widget.label!,
            overflow: TextOverflow.ellipsis,
            style: widget.labelStyle ?? MType.caption,
          ),
        ),
      ],
    );
  }
}

enum MBannerKind { info, warning, error, success }

/// An inline message with optional actions.
class MBanner extends StatelessWidget {
  const MBanner({
    required this.message,
    this.kind = MBannerKind.info,
    this.title,
    this.icon,
    this.actions = const [],
    this.busy = false,
    super.key,
  });

  final String message;
  final String? title;
  final MBannerKind kind;
  final IconData? icon;
  final List<Widget> actions;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final color = switch (kind) {
      MBannerKind.info => MColors.accent,
      MBannerKind.warning => MColors.warn,
      MBannerKind.error => MColors.bad,
      MBannerKind.success => MColors.good,
    };
    final glyph =
        icon ??
        switch (kind) {
          MBannerKind.info => Icons.info_outline_sharp,
          MBannerKind.warning => Icons.warning_amber_sharp,
          MBannerKind.error => Icons.error_outline_sharp,
          MBannerKind.success => Icons.check_circle_outline_sharp,
        };

    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.fromLTRB(
          MSpace.lg,
          MSpace.md,
          MSpace.md,
          MSpace.md,
        ),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.09),
          borderRadius: MRadius.medium,
          border: Border.all(color: color.withValues(alpha: 0.35)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: busy
                      ? SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: color,
                          ),
                        )
                      : Icon(glyph, size: 19, color: color),
                ),
                const SizedBox(width: MSpace.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (title != null) ...[
                        Text(title!, style: MType.bodyStrong),
                        const SizedBox(height: MSpace.xxs),
                      ],
                      Text(message, style: MType.body),
                    ],
                  ),
                ),
              ],
            ),
            if (actions.isNotEmpty)
              Align(
                alignment: Alignment.centerRight,
                child: Wrap(spacing: MSpace.xs, children: actions),
              ),
          ],
        ),
      ),
    );
  }
}

/// The Mousely mark: a gradient tile with a glow.
class MBrandMark extends StatelessWidget {
  const MBrandMark({this.size = 64, super.key});

  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(
        color: MColors.accent,
        borderRadius: MRadius.small,
      ),
      child: Icon(
        Icons.mouse_outlined,
        size: size * 0.52,
        color: MColors.onAccent,
      ),
    ),
  );
}

/// An empty or waiting state: icon, title, explanation.
class MEmptyState extends StatelessWidget {
  const MEmptyState({
    required this.title,
    required this.message,
    this.icon,
    this.leading,
    super.key,
  });

  final String title;
  final String message;
  final IconData? icon;
  final Widget? leading;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(
      vertical: MSpace.xxl,
      horizontal: MSpace.xl,
    ),
    child: Column(
      children: [
        leading ??
            Icon(
              icon ?? Icons.inbox_outlined,
              size: 30,
              color: MColors.textMuted,
            ),
        const SizedBox(height: MSpace.md),
        Text(title, style: MType.title, textAlign: TextAlign.center),
        const SizedBox(height: MSpace.xs),
        Text(message, style: MType.caption, textAlign: TextAlign.center),
      ],
    ),
  );
}

/// A confirmation dialog in the app's style. Resolves true when confirmed.
Future<bool> showMConfirm(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  bool destructive = false,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actionsPadding: const EdgeInsets.fromLTRB(
        MSpace.lg,
        0,
        MSpace.lg,
        MSpace.lg,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: destructive
              ? FilledButton.styleFrom(backgroundColor: MColors.bad)
              : null,
          onPressed: () => Navigator.pop(context, true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return result ?? false;
}

/// Saves a value after the user stops changing it, so a dragged slider does
/// not write to disk on every frame.
class MDebouncer {
  MDebouncer([this.delay = const Duration(milliseconds: 300)]);

  final Duration delay;
  Timer? _timer;

  void call(void Function() action) {
    _timer?.cancel();
    _timer = Timer(delay, action);
  }

  void dispose() => _timer?.cancel();
}

/// A square on/off switch, to match the squared look.
class MToggle extends StatelessWidget {
  const MToggle({required this.value, required this.onChanged, super.key});

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Semantics(
    toggled: value,
    child: GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onChanged(!value);
      },
      child: AnimatedContainer(
        duration: MMotion.fast,
        curve: MMotion.standard,
        width: 46,
        height: 26,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: value ? MColors.accent : MColors.surfaceTop,
          borderRadius: MRadius.small,
          border: Border.all(color: value ? MColors.accent : MColors.border),
        ),
        child: AnimatedAlign(
          duration: MMotion.fast,
          curve: MMotion.standard,
          alignment: value ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            width: 18,
            height: 18,
            color: value ? MColors.onAccent : MColors.textMuted,
          ),
        ),
      ),
    ),
  );
}

/// One destination in [MDock].
class MDockItem<T> {
  const MDockItem(this.value, this.icon, this.label, {this.tint});

  final T value;
  final IconData icon;
  final String label;

  /// Fill for this tab when selected; the accent unless set.
  final Color? tint;
}

/// The bottom navigation: a strip of square cells, the active one filled.
class MDock<T> extends StatelessWidget {
  const MDock({
    required this.value,
    required this.items,
    required this.onChanged,
    this.vertical = false,
    super.key,
  });

  final T value;
  final List<MDockItem<T>> items;
  final ValueChanged<T> onChanged;

  /// A column down the side instead of a row along the bottom (landscape).
  final bool vertical;

  @override
  Widget build(BuildContext context) {
    final cells = <Widget>[];
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      final selected = item.value == value;
      final fill = item.tint ?? MColors.accent;
      cells.add(
        Expanded(
          child: Semantics(
            selected: selected,
            button: true,
            label: item.label,
            excludeSemantics: true,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                if (selected) return;
                HapticFeedback.selectionClick();
                onChanged(item.value);
              },
              child: AnimatedContainer(
                duration: MMotion.fast,
                curve: MMotion.standard,
                decoration: BoxDecoration(
                  color: selected ? fill : Colors.transparent,
                  border: i == 0
                      ? null
                      : vertical
                      ? const Border(top: BorderSide(color: MColors.border))
                      : const Border(left: BorderSide(color: MColors.border)),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      item.icon,
                      size: 21,
                      color: selected ? MColors.onAccent : MColors.textMuted,
                    ),
                    if (!vertical) ...[
                      const SizedBox(height: 3),
                      Text(
                        item.label.toUpperCase(),
                        maxLines: 1,
                        overflow: TextOverflow.clip,
                        style: MType.label.copyWith(
                          fontSize: 9,
                          letterSpacing: 0.8,
                          color: selected
                              ? MColors.onAccent
                              : MColors.textMuted,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }
    return Container(
      decoration: const BoxDecoration(
        color: MColors.surface,
        border: Border.fromBorderSide(BorderSide(color: MColors.border)),
      ),
      child: vertical ? Column(children: cells) : Row(children: cells),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mousely_protocol/mousely_protocol.dart' as proto;
import 'package:mousely_ui/mousely_ui.dart';

import '../connection.dart';
import '../storage.dart';
import '../text_diff.dart';
import 'gesture_guide.dart';
import 'presentation.dart';
import 'settings_screen.dart';
import 'trackpad.dart';

enum _Mode { trackpad, present }

/// The screen you spend your time on: the trackpad and the presenter.
///
/// Adapts to the space it has: portrait puts the mouse buttons under the pad,
/// landscape puts them beside it, and a tablet shows trackpad and presenter
/// side by side.
class ControlScreen extends StatefulWidget {
  const ControlScreen({required this.link, required this.storage, super.key});

  final MouselyLink link;
  final Storage storage;

  @override
  State<ControlScreen> createState() => _ControlScreenState();
}

class _ControlScreenState extends State<ControlScreen> {
  _Mode _mode = _Mode.trackpad;
  final _trackpadKey = GlobalKey<TrackpadSurfaceState>();

  bool _keyboardOpen = false;

  /// Set when the PC asked for the keyboard rather than the user.
  bool _keyboardWasAutomatic = false;

  /// The sheet's navigator, so the PC can close a keyboard it opened.
  NavigatorState? _keyboardNavigator;

  /// Distinguishes us closing the keyboard from the user swiping it away.
  bool _keyboardClosingItself = false;

  /// The user swiped away a keyboard we opened for them: stay out of the way
  /// until focus leaves the text field, or until they ask for it themselves.
  bool _autoKeyboardDeclined = false;

  MouselyLink get link => widget.link;
  AppSettings get settings => widget.storage.settings;

  @override
  void initState() {
    super.initState();
    link.addListener(_refresh);
    link.onKeyboardHint = _onKeyboardHint;
    // First time on the trackpad: show what the fingers can do.
    if (!settings.guideSeen) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _showGuide());
    }
  }

  @override
  void dispose() {
    link.removeListener(_refresh);
    link.onKeyboardHint = null;
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  Future<void> _showGuide() async {
    if (!mounted) return;
    settings.guideSeen = true;
    await widget.storage.saveSettings();
    if (!mounted) return;
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => const GestureGuideScreen()));
  }

  void _onSettingsChanged() {
    _trackpadKey.currentState?.reloadSettings();
    link.sendFeel();
    setState(() {});
  }

  Future<void> _openSettings() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => SettingsScreen(
        link: link,
        storage: widget.storage,
        onChanged: _onSettingsChanged,
      ),
    ),
  );

  // -------------------------------------------------------------------------
  // Keyboard
  // -------------------------------------------------------------------------

  void _onKeyboardHint(bool textFieldFocused) {
    if (!mounted || !settings.autoKeyboard) return;

    if (!textFieldFocused) {
      // Focus left the field, which clears the slate: the next field the user
      // clicks is a fresh decision.
      _autoKeyboardDeclined = false;
      if (_keyboardOpen && _keyboardWasAutomatic) {
        _keyboardClosingItself = true;
        _keyboardNavigator?.pop();
      }
      return;
    }

    if (_keyboardOpen || _autoKeyboardDeclined) return;
    // Presenting is a standing-up, no-typing mode.
    if (_mode != _Mode.trackpad && !_isTablet(context)) return;
    _openKeyboard(automatic: true);
  }

  void _openKeyboard({bool automatic = false}) {
    if (_keyboardOpen) return;
    _keyboardOpen = true;
    _keyboardWasAutomatic = automatic;
    _keyboardClosingItself = false;
    _keyboardNavigator = Navigator.of(context);
    if (!automatic) _autoKeyboardDeclined = false;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => _KeyboardSheet(link: link),
    ).whenComplete(() {
      // Every way the sheet can close passes through here. Only the user
      // dismissing a sheet we opened counts as "not now".
      if (_keyboardWasAutomatic && !_keyboardClosingItself) {
        _autoKeyboardDeclined = true;
      }
      _keyboardOpen = false;
      _keyboardWasAutomatic = false;
      _keyboardClosingItself = false;
      _keyboardNavigator = null;
    });
  }

  // -------------------------------------------------------------------------
  // Layout
  // -------------------------------------------------------------------------

  static bool _isTablet(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return size.shortestSide >= 600 && size.width >= 840;
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final landscape = size.width > size.height;
    final tablet = _isTablet(context);

    final trackpad = TrackpadSurface(
      key: _trackpadKey,
      link: link,
      settings: settings,
      buttonsBeside: landscape && !tablet,
    );
    final presenter = PresentationPanel(
      link: link,
      settings: settings,
      onSettingsChanged: widget.storage.saveSettings,
    );

    final Widget body;
    if (tablet) {
      body = Padding(
        padding: const EdgeInsets.fromLTRB(MSpace.lg, 0, MSpace.lg, MSpace.lg),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: trackpad),
            const SizedBox(width: MSpace.lg),
            SizedBox(width: 380, child: presenter),
          ],
        ),
      );
    } else {
      body = AnimatedSwitcher(
        duration: MMotion.medium,
        switchInCurve: MMotion.emphasized,
        switchOutCurve: Curves.easeIn,
        transitionBuilder: (child, animation) {
          final fromRight = child.key == const ValueKey(_Mode.present);
          return FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween(
                begin: Offset(fromRight ? 0.06 : -0.06, 0),
                end: Offset.zero,
              ).animate(animation),
              child: child,
            ),
          );
        },
        child: _mode == _Mode.trackpad
            ? Padding(
                key: const ValueKey(_Mode.trackpad),
                padding: const EdgeInsets.fromLTRB(
                  MSpace.lg,
                  0,
                  MSpace.lg,
                  MSpace.lg,
                ),
                child: trackpad,
              )
            : KeyedSubtree(
                key: const ValueKey(_Mode.present),
                child: presenter,
              ),
      );
    }

    final modeSwitch = MSegmented<_Mode>(
      value: _mode,
      height: 42,
      segments: const [
        MChoice(_Mode.trackpad, 'Trackpad', icon: Icons.touch_app_rounded),
        MChoice(_Mode.present, 'Present', icon: Icons.co_present_rounded),
      ],
      onChanged: (m) => setState(() => _mode = m),
    );

    return Scaffold(
      body: SafeArea(
        child: Stack(
          children: [
            Column(
              children: [
                _TopBar(
                  link: link,
                  onKeyboard: _openKeyboard,
                  onSettings: _openSettings,
                  center: landscape && !tablet ? modeSwitch : null,
                ),
                if (!landscape && !tablet)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      MSpace.lg,
                      0,
                      MSpace.lg,
                      MSpace.md,
                    ),
                    child: modeSwitch,
                  ),
                Expanded(child: body),
              ],
            ),
            _ReconnectOverlay(link: link),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.link,
    required this.onKeyboard,
    required this.onSettings,
    this.center,
  });

  final MouselyLink link;
  final VoidCallback onKeyboard;
  final VoidCallback onSettings;
  final Widget? center;

  @override
  Widget build(BuildContext context) {
    final connected = link.connected;
    final status = Expanded(
      child: Row(
        children: [
          MStatusDot(
            color: connected ? MColors.good : MColors.warn,
            pulse: !connected,
          ),
          const SizedBox(width: MSpace.sm),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  link.currentHost?.hostName ?? 'PC',
                  overflow: TextOverflow.ellipsis,
                  style: MType.title,
                ),
                // Only this line listens to latency, so a ping repaints one
                // label rather than the screen.
                ValueListenableBuilder<int?>(
                  valueListenable: link.latencyMs,
                  builder: (context, latency, _) => Text(
                    !connected
                        ? 'Reconnecting…'
                        : latency == null
                        ? 'Connected · encrypted'
                        : '$latency ms · encrypted',
                    style: MType.caption.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        MSpace.xl,
        MSpace.sm,
        MSpace.sm,
        MSpace.md,
      ),
      child: Row(
        children: [
          status,
          if (center != null) ...[
            SizedBox(width: 300, child: center),
            const Spacer(),
          ],
          IconButton(
            tooltip: 'Type on the PC',
            icon: const Icon(Icons.keyboard_rounded),
            onPressed: onKeyboard,
          ),
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Icons.tune_rounded),
            onPressed: onSettings,
          ),
        ],
      ),
    );
  }
}

/// Covers the controls while the link is down, so nothing the user does is
/// silently dropped, and offers the way out.
class _ReconnectOverlay extends StatelessWidget {
  const _ReconnectOverlay({required this.link});

  final MouselyLink link;

  @override
  Widget build(BuildContext context) {
    final down = !link.connected;
    return Positioned.fill(
      child: IgnorePointer(
        ignoring: !down,
        child: AnimatedOpacity(
          opacity: down ? 1 : 0,
          duration: MMotion.medium,
          child: ColoredBox(
            color: MColors.background.withValues(alpha: 0.8),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 380),
                child: Padding(
                  padding: const EdgeInsets.all(MSpace.xxl),
                  child: MCard(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox(
                          width: 28,
                          height: 28,
                          child: CircularProgressIndicator(strokeWidth: 2.5),
                        ),
                        const SizedBox(height: MSpace.lg),
                        Text(
                          'Reconnecting to '
                          '${link.currentHost?.hostName ?? 'your PC'}',
                          textAlign: TextAlign.center,
                          style: MType.title,
                        ),
                        const SizedBox(height: MSpace.xs),
                        Text(
                          link.message ?? 'Trying to reach it again…',
                          textAlign: TextAlign.center,
                          style: MType.caption,
                        ),
                        const SizedBox(height: MSpace.lg),
                        MButton(
                          label: 'Choose another PC',
                          kind: MButtonKind.ghost,
                          height: 44,
                          onPressed: link.disconnect,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Typing on the PC. Each change is mirrored as keystrokes, so autocorrect,
/// suggestions and edits in the middle all arrive correctly.
class _KeyboardSheet extends StatefulWidget {
  const _KeyboardSheet({required this.link});

  final MouselyLink link;

  @override
  State<_KeyboardSheet> createState() => _KeyboardSheetState();
}

class _KeyboardSheetState extends State<_KeyboardSheet> {
  final _controller = TextEditingController();
  String _sent = '';

  MouselyLink get link => widget.link;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    final diff = textDiff(_sent, value);
    for (var i = 0; i < diff.backspaces; i++) {
      link.key(proto.SpecialKey.backspace);
    }
    if (diff.insert.isNotEmpty) link.typeText(diff.insert);
    _sent = value;
  }

  void _key(proto.SpecialKey key) {
    HapticFeedback.selectionClick();
    link.key(key);
  }

  void _enter() {
    _key(proto.SpecialKey.enter);
    _controller.clear();
    _sent = '';
  }

  @override
  Widget build(BuildContext context) {
    Widget chip(String label, VoidCallback onTap, {IconData? icon}) => Padding(
      padding: const EdgeInsets.only(right: MSpace.sm),
      child: MPressable(
        onTap: onTap,
        haptic: false,
        semanticLabel: label,
        child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: MSpace.md),
          alignment: Alignment.center,
          decoration: const BoxDecoration(
            color: MColors.surfaceHigh,
            borderRadius: MRadius.small,
            border: Border.fromBorderSide(BorderSide(color: MColors.border)),
          ),
          child: icon != null
              ? Icon(icon, size: 18, color: MColors.textSecondary)
              : Text(label, style: MType.bodyStrong.copyWith(fontSize: 13)),
        ),
      ),
    );

    return Padding(
      padding: EdgeInsets.fromLTRB(
        MSpace.xl,
        0,
        MSpace.xl,
        MediaQuery.viewInsetsOf(context).bottom + MSpace.lg,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Type on the PC', style: MType.headline),
          const SizedBox(height: MSpace.xs),
          const Text(
            'Sent as you type. Corrections are mirrored too.',
            style: MType.caption,
          ),
          const SizedBox(height: MSpace.lg),
          TextField(
            controller: _controller,
            autofocus: true,
            style: MType.bodyStrong.copyWith(fontSize: 16),
            textInputAction: TextInputAction.send,
            decoration: const InputDecoration(hintText: 'Start typing…'),
            onChanged: _onChanged,
            onSubmitted: (_) => _enter(),
          ),
          const SizedBox(height: MSpace.md),
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                chip('Enter', _enter),
                chip('Tab', () => _key(proto.SpecialKey.tab)),
                chip('Esc', () => _key(proto.SpecialKey.escape)),
                chip(
                  'Backspace',
                  () => _key(proto.SpecialKey.backspace),
                  icon: Icons.backspace_outlined,
                ),
                chip('Delete', () => _key(proto.SpecialKey.delete)),
                chip(
                  'Left',
                  () => _key(proto.SpecialKey.arrowLeft),
                  icon: Icons.keyboard_arrow_left_rounded,
                ),
                chip(
                  'Up',
                  () => _key(proto.SpecialKey.arrowUp),
                  icon: Icons.keyboard_arrow_up_rounded,
                ),
                chip(
                  'Down',
                  () => _key(proto.SpecialKey.arrowDown),
                  icon: Icons.keyboard_arrow_down_rounded,
                ),
                chip(
                  'Right',
                  () => _key(proto.SpecialKey.arrowRight),
                  icon: Icons.keyboard_arrow_right_rounded,
                ),
                chip('Home', () => _key(proto.SpecialKey.home)),
                chip('End', () => _key(proto.SpecialKey.end)),
                chip('Page up', () => _key(proto.SpecialKey.pageUp)),
                chip('Page down', () => _key(proto.SpecialKey.pageDown)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

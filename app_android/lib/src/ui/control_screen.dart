import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mousely_protocol/mousely_protocol.dart' as proto;
import 'package:mousely_ui/mousely_ui.dart';

import '../connection.dart';
import '../storage.dart';
import '../text_diff.dart';
import 'claude_panel.dart';
import 'gamepad_panel.dart';
import 'gesture_guide.dart';
import 'media_panel.dart';
import 'presentation.dart';
import 'settings_screen.dart';
import 'trackpad.dart';

enum _Tab { trackpad, present, gamepad, media, claude }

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
  _Tab _tab = _Tab.trackpad;

  /// Where the gamepad's exit button goes back to.
  _Tab _beforeGamepad = _Tab.trackpad;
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
    if (_tab == _Tab.gamepad) _leaveGamepadMode();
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
    if (_tab != _Tab.trackpad) return;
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
  // Tabs
  // -------------------------------------------------------------------------

  void _setTab(_Tab tab) {
    if (tab == _tab) return;
    if (tab == _Tab.gamepad) {
      _beforeGamepad = _tab;
      // A controller is held sideways and uses the whole screen.
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else if (_tab == _Tab.gamepad) {
      _leaveGamepadMode();
    }
    setState(() => _tab = tab);
  }

  void _leaveGamepadMode() {
    SystemChrome.setPreferredOrientations(const []);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  static const _tabs = [
    MDockItem(_Tab.trackpad, Icons.touch_app_outlined, 'Pad'),
    MDockItem(_Tab.present, Icons.co_present_outlined, 'Present'),
    MDockItem(_Tab.gamepad, Icons.sports_esports_outlined, 'Game'),
    MDockItem(_Tab.media, Icons.play_circle_outline, 'Media'),
    MDockItem(
      _Tab.claude,
      Icons.auto_awesome_outlined,
      'Claude',
      tint: MColors.claude,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final landscape = size.width > size.height;

    if (_tab == _Tab.gamepad) {
      return Scaffold(
        body: SafeArea(
          child: Stack(
            children: [
              GamepadPanel(link: link, onExit: () => _setTab(_beforeGamepad)),
              _ReconnectOverlay(link: link),
            ],
          ),
        ),
      );
    }

    final Widget page = switch (_tab) {
      _Tab.trackpad => Padding(
        padding: const EdgeInsets.fromLTRB(MSpace.lg, 0, MSpace.lg, MSpace.md),
        child: TrackpadSurface(
          key: _trackpadKey,
          link: link,
          settings: settings,
          buttonsBeside: landscape,
        ),
      ),
      _Tab.present => PresentationPanel(
        link: link,
        settings: settings,
        onSettingsChanged: widget.storage.saveSettings,
      ),
      _Tab.media => MediaPanel(link: link),
      _Tab.claude => ClaudePanel(link: link),
      _Tab.gamepad => const SizedBox.shrink(),
    };

    final body = AnimatedSwitcher(
      duration: MMotion.medium,
      switchInCurve: MMotion.emphasized,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: SlideTransition(
          position: Tween(
            begin: const Offset(0, 0.02),
            end: Offset.zero,
          ).animate(animation),
          child: child,
        ),
      ),
      child: KeyedSubtree(key: ValueKey(_tab), child: page),
    );

    final dock = MDock<_Tab>(
      value: _tab,
      items: _tabs,
      vertical: landscape,
      onChanged: _setTab,
    );

    final content = Column(
      children: [
        _TopBar(
          link: link,
          onKeyboard: _openKeyboard,
          onSettings: _openSettings,
        ),
        Expanded(child: body),
      ],
    );

    return Scaffold(
      body: SafeArea(
        child: Stack(
          children: [
            if (landscape)
              Row(
                children: [
                  SizedBox(width: 60, child: dock),
                  Expanded(child: content),
                ],
              )
            else
              Column(
                children: [
                  Expanded(child: content),
                  SizedBox(height: 62, child: dock),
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
  });

  final MouselyLink link;
  final VoidCallback onKeyboard;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    final connected = link.connected;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        MSpace.lg,
        MSpace.md,
        MSpace.xs,
        MSpace.md,
      ),
      child: Row(
        children: [
          MStatusDot(
            color: connected ? MColors.accent : MColors.warn,
            pulse: !connected,
          ),
          const SizedBox(width: MSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  (link.currentHost?.hostName ?? 'PC').toUpperCase(),
                  overflow: TextOverflow.ellipsis,
                  style: MType.title,
                ),
                const SizedBox(height: 2),
                // Only this line listens to latency, so a ping repaints one
                // label rather than the screen.
                ValueListenableBuilder<int?>(
                  valueListenable: link.latencyMs,
                  builder: (context, latency, _) => Text(
                    !connected
                        ? 'RECONNECTING…'
                        : latency == null
                        ? 'CONNECTED · TLS'
                        : '${latency.toString().padLeft(2, '0')} MS · TLS',
                    style: MType.readout,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Type on the PC',
            icon: const Icon(Icons.keyboard_outlined),
            onPressed: onKeyboard,
          ),
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Icons.tune),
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
                  icon: Icons.keyboard_arrow_left_sharp,
                ),
                chip(
                  'Up',
                  () => _key(proto.SpecialKey.arrowUp),
                  icon: Icons.keyboard_arrow_up_sharp,
                ),
                chip(
                  'Down',
                  () => _key(proto.SpecialKey.arrowDown),
                  icon: Icons.keyboard_arrow_down_sharp,
                ),
                chip(
                  'Right',
                  () => _key(proto.SpecialKey.arrowRight),
                  icon: Icons.keyboard_arrow_right_sharp,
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

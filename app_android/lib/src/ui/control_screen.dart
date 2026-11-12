import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mousely_protocol/mousely_protocol.dart' as proto;

import '../connection.dart';
import '../storage.dart';
import 'presentation.dart';
import 'settings_screen.dart';
import 'theme.dart';
import 'trackpad.dart';

/// The connected experience: a trackpad and a presentation remote, one swipe
/// apart. Switching between the two is the gesture Mousely is built around —
/// trackpad while seated, presentation controls once you stand up.
class ControlScreen extends StatefulWidget {
  const ControlScreen({
    required this.link,
    required this.storage,
    super.key,
  });

  final MouselyLink link;
  final Storage storage;

  @override
  State<ControlScreen> createState() => _ControlScreenState();
}

class _ControlScreenState extends State<ControlScreen> {
  int _tab = 0;

  /// Whether the typing sheet is currently up, and whether it got there on its
  /// own. Only a sheet we opened automatically is closed again automatically —
  /// one the user asked for stays until they dismiss it.
  bool _keyboardOpen = false;
  bool _keyboardWasAutomatic = false;
  NavigatorState? _keyboardNavigator;

  /// Set while we are closing the sheet ourselves, so the completion handler
  /// can tell our own pop apart from the user swiping it away.
  bool _keyboardClosingItself = false;

  /// The user swiped away a sheet we opened for them. Taking that as "not
  /// now" rather than re-deciding on the next click, we stay out of the way
  /// until focus leaves the field entirely — or until they ask for the
  /// keyboard themselves.
  bool _autoKeyboardDeclined = false;

  MouselyLink get link => widget.link;

  @override
  void initState() {
    super.initState();
    link.addListener(_refresh);
    link.onKeyboardHint = _onKeyboardHint;
  }

  @override
  void dispose() {
    link.removeListener(_refresh);
    link.onKeyboardHint = null;
    super.dispose();
  }

  /// The PC has told us where focus landed after a click.
  void _onKeyboardHint(bool textFieldFocused) {
    if (!mounted || !widget.storage.settings.autoKeyboard) return;

    if (!textFieldFocused) {
      // Focus has left the field, which clears the slate: the next text field
      // the user clicks is a fresh decision.
      _autoKeyboardDeclined = false;
      if (_keyboardOpen && _keyboardWasAutomatic) {
        _keyboardClosingItself = true;
        _keyboardNavigator?.pop();
      }
      return;
    }

    if (_keyboardOpen || _autoKeyboardDeclined) return;

    // Presentation mode is a standing-up, no-typing mode. A hint that arrives
    // just after the user switched tabs should not drag them back.
    if (_tab != 0) return;

    _openKeyboard(automatic: true);
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              _topBar(context),
              _modeSwitch(context),
              const SizedBox(height: 12),
              Expanded(
                child: _tab == 0
                    ? Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                        child: TrackpadSurface(
                          link: link,
                          settings: widget.storage.settings,
                        ),
                      )
                    : PresentationPanel(
                        link: link,
                        settings: widget.storage.settings,
                        onSettingsChanged: () =>
                            widget.storage.saveSettings(),
                      ),
              ),
            ],
          ),
        ),
      );

  Widget _topBar(BuildContext context) {
    final reconnecting = link.state != LinkState.connected;

    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 10, 10, 10),
      child: Row(
        children: [
          Container(
            width: 9,
            height: 9,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: reconnecting ? MouselyTheme.warn : MouselyTheme.good,
              boxShadow: [
                BoxShadow(
                  color: (reconnecting ? MouselyTheme.warn : MouselyTheme.good)
                      .withValues(alpha: 0.5),
                  blurRadius: 8,
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  link.currentHost?.hostName ?? 'Connected',
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                // Only this line listens to latency, so a ping updates one
                // label rather than rebuilding the screen.
                ValueListenableBuilder<int?>(
                  valueListenable: link.latencyMs,
                  builder: (context, latency, _) => Text(
                    reconnecting
                        ? (link.message ?? 'Reconnecting…')
                        : latency == null
                            ? 'Connected'
                            : '$latency ms',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.keyboard_alt_outlined, size: 21),
            color: MouselyTheme.textSecondary,
            tooltip: 'Type on the PC',
            onPressed: _openKeyboard,
          ),
          IconButton(
            icon: const Icon(Icons.tune, size: 21),
            color: MouselyTheme.textSecondary,
            tooltip: 'Settings',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => SettingsScreen(
                  link: link,
                  storage: widget.storage,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _modeSwitch(BuildContext context) => Container(
        margin: const EdgeInsets.symmetric(horizontal: 16),
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: MouselyTheme.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: MouselyTheme.border),
        ),
        child: Row(
          children: [
            _modeTab(context, 0, Icons.touch_app_outlined, 'Trackpad'),
            _modeTab(context, 1, Icons.co_present_outlined, 'Present'),
          ],
        ),
      );

  Widget _modeTab(BuildContext context, int index, IconData icon, String label) {
    final selected = _tab == index;
    return Expanded(
      child: GestureDetector(
        onTap: () {
          if (_tab == index) return;
          HapticFeedback.selectionClick();
          setState(() => _tab = index);
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(vertical: 11),
          decoration: BoxDecoration(
            color: selected ? MouselyTheme.accent : Colors.transparent,
            borderRadius: BorderRadius.circular(11),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 17,
                color:
                    selected ? Colors.white : MouselyTheme.textSecondary,
              ),
              const SizedBox(width: 8),
              Text(
                label,
                style: TextStyle(
                  color:
                      selected ? Colors.white : MouselyTheme.textSecondary,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// A sheet that forwards typing to the PC, including Enter and Backspace,
  /// for filling in a URL or a login without walking back to the keyboard.
  void _openKeyboard({bool automatic = false}) {
    if (_keyboardOpen) return;

    final controller = TextEditingController();
    var previous = '';

    _keyboardOpen = true;
    _keyboardWasAutomatic = automatic;
    _keyboardClosingItself = false;
    _keyboardNavigator = Navigator.of(context);

    // Asking for the keyboard by hand withdraws any earlier refusal.
    if (!automatic) _autoKeyboardDeclined = false;

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: MouselyTheme.surface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => Padding(
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          top: 20,
          bottom: MediaQuery.viewInsetsOf(context).bottom + 20,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Type on the PC',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text('Everything you type here is sent as you type it.',
                style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 16),
            TextField(
              controller: controller,
              autofocus: true,
              style: const TextStyle(color: MouselyTheme.textPrimary),
              decoration: InputDecoration(
                filled: true,
                fillColor: MouselyTheme.background,
                enabledBorder: OutlineInputBorder(
                  borderSide: const BorderSide(color: MouselyTheme.border),
                  borderRadius: BorderRadius.circular(12),
                ),
                focusedBorder: OutlineInputBorder(
                  borderSide: const BorderSide(color: MouselyTheme.accent),
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onChanged: (value) {
                // Send only what changed, so held-down backspace and fast
                // typing both behave.
                if (value.length > previous.length &&
                    value.startsWith(previous)) {
                  link.typeText(value.substring(previous.length));
                } else if (value.length < previous.length &&
                    previous.startsWith(value)) {
                  for (var i = 0; i < previous.length - value.length; i++) {
                    link.key(proto.SpecialKey.backspace);
                  }
                }
                previous = value;
              },
              onSubmitted: (_) {
                link.key(proto.SpecialKey.enter);
                controller.clear();
                previous = '';
              },
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: MouselyButton(
                    label: 'Enter',
                    compact: true,
                    height: 46,
                    onPressed: () {
                      link.key(proto.SpecialKey.enter);
                      controller.clear();
                      previous = '';
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: MouselyButton(
                    label: 'Tab',
                    compact: true,
                    height: 46,
                    onPressed: () => link.key(proto.SpecialKey.tab),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: MouselyButton(
                    label: 'Esc',
                    compact: true,
                    height: 46,
                    onPressed: () => link.key(proto.SpecialKey.escape),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ).whenComplete(() {
      // Covers every way the sheet can go away: the close button, a swipe
      // down, the back gesture, or us popping it when focus left the field.
      // Only the first three are the user saying no.
      if (_keyboardWasAutomatic && !_keyboardClosingItself) {
        _autoKeyboardDeclined = true;
      }
      _keyboardOpen = false;
      _keyboardWasAutomatic = false;
      _keyboardClosingItself = false;
      _keyboardNavigator = null;
    });
  }
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mousely_protocol/mousely_protocol.dart' as proto;
import 'package:mousely_ui/mousely_ui.dart';

import '../connection.dart';
import 'keys.dart';

/// A remote for Claude Desktop and Claude Code running on the PC: pick a
/// window, approve or reject what Claude wants to do, stop it, move around,
/// and send it a prompt typed (or dictated with your keyboard's mic) on the
/// phone.
class ClaudePanel extends StatefulWidget {
  const ClaudePanel({required this.link, super.key});

  final MouselyLink link;

  @override
  State<ClaudePanel> createState() => _ClaudePanelState();
}

class _ClaudePanelState extends State<ClaudePanel> {
  final _prompt = TextEditingController();
  Timer? _poll;
  String? _selected;

  MouselyLink get link => widget.link;

  @override
  void initState() {
    super.initState();
    // The PC is asked which Claude windows are open while this tab shows.
    _refresh();
    _poll = Timer.periodic(const Duration(seconds: 2), (_) => _refresh());
  }

  @override
  void dispose() {
    _poll?.cancel();
    _prompt.dispose();
    super.dispose();
  }

  void _refresh() => link.claude(proto.ClaudeAction.list);

  String? _target(List<proto.ClaudeWindowInfo> windows) {
    if (windows.isEmpty) return null;
    if (windows.any((w) => w.id == _selected)) return _selected;
    return windows.first.id;
  }

  void _do(proto.ClaudeAction action, List<proto.ClaudeWindowInfo> windows) {
    final id = _target(windows);
    if (id == null) return;
    link.claude(action, windowId: id);
  }

  void _send(List<proto.ClaudeWindowInfo> windows) {
    final text = _prompt.text.trim();
    final id = _target(windows);
    if (text.isEmpty || id == null) return;
    HapticFeedback.mediumImpact();
    link.claude(proto.ClaudeAction.prompt, windowId: id, text: text);
    _prompt.clear();
    FocusScope.of(context).unfocus();
  }

  @override
  Widget build(
    BuildContext context,
  ) => ValueListenableBuilder<List<proto.ClaudeWindowInfo>>(
    valueListenable: link.claudeWindows,
    builder: (context, windows, _) {
      final id = _target(windows);
      final current = windows.where((w) => w.id == id).firstOrNull;
      final waiting =
          current != null &&
          RegExp(
            r'approv|permission|waiting|allow',
            caseSensitive: false,
          ).hasMatch(current.title);

      Widget action(
        String label,
        proto.ClaudeAction a, {
        IconData? icon,
        bool filled = false,
        Color? tint,
      }) => MKey(
        label: label,
        icon: icon,
        filled: filled,
        tint: tint,
        iconSize: 20,
        fontSize: 11,
        onTap: () => _do(a, windows),
      );

      return Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(
                MSpace.lg,
                MSpace.sm,
                MSpace.lg,
                MSpace.lg,
              ),
              children: [
                PanelHeader(
                  title: current == null
                      ? 'Claude'
                      : current.kind == proto.ClaudeKind.code
                      ? 'Claude Code'
                      : 'Claude Desktop',
                  status: current == null
                      ? 'No Claude window open on the PC'
                      : waiting
                      ? 'Waiting for you'
                      : current.title,
                  tint: MColors.claude,
                ),
                const SizedBox(height: MSpace.md),
                if (windows.length > 1) ...[
                  SizedBox(
                    height: 40,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: windows.length,
                      separatorBuilder: (_, _) =>
                          const SizedBox(width: MSpace.sm),
                      itemBuilder: (context, i) {
                        final w = windows[i];
                        final on = w.id == id;
                        return GestureDetector(
                          onTap: () => setState(() => _selected = w.id),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: MSpace.md,
                            ),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: on ? MColors.claude : MColors.surface,
                              border: Border.all(
                                color: on ? MColors.claude : MColors.border,
                              ),
                            ),
                            child: Text(
                              '${w.kind == proto.ClaudeKind.code ? 'CODE' : 'DESKTOP'} · '
                              '${w.title.length > 18 ? '${w.title.substring(0, 18)}…' : w.title}',
                              style: MType.readout.copyWith(
                                color: on
                                    ? MColors.onAccent
                                    : MColors.textSecondary,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: MSpace.md),
                ],
                if (current == null)
                  Container(
                    padding: const EdgeInsets.all(MSpace.lg),
                    decoration: const BoxDecoration(
                      color: MColors.surface,
                      border: Border(
                        left: BorderSide(color: MColors.claude, width: 3),
                      ),
                    ),
                    child: const Text(
                      'Open Claude Desktop, or run claude in a terminal, '
                      'on the PC. It shows up here within a couple of '
                      'seconds.',
                      style: MType.body,
                    ),
                  )
                else ...[
                  // Permission prompts: the three answers Claude Code
                  // offers.
                  Container(
                    padding: const EdgeInsets.all(MSpace.md),
                    decoration: BoxDecoration(
                      color: MColors.surface,
                      border: Border(
                        left: BorderSide(
                          color: waiting
                              ? MColors.claude
                              : MColors.borderStrong,
                          width: 3,
                        ),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          waiting ? 'CLAUDE IS ASKING' : 'WHEN CLAUDE ASKS',
                          style: MType.label,
                        ),
                        const SizedBox(height: MSpace.sm),
                        SizedBox(
                          height: 56,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(
                                flex: 2,
                                child: action(
                                  'Approve',
                                  proto.ClaudeAction.approve,
                                  filled: true,
                                  tint: MColors.accent,
                                ),
                              ),
                              const SizedBox(width: MSpace.sm),
                              Expanded(
                                child: action(
                                  'Always',
                                  proto.ClaudeAction.approveAlways,
                                ),
                              ),
                              const SizedBox(width: MSpace.sm),
                              Expanded(
                                child: action(
                                  'Reject',
                                  proto.ClaudeAction.reject,
                                  tint: MColors.bad,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: MSpace.md),
                  SizedBox(
                    height: 56,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: action(
                            'Up',
                            proto.ClaudeAction.up,
                            icon: Icons.keyboard_arrow_up,
                          ),
                        ),
                        const SizedBox(width: MSpace.sm),
                        Expanded(
                          child: action(
                            'Enter',
                            proto.ClaudeAction.enter,
                            icon: Icons.keyboard_return,
                          ),
                        ),
                        const SizedBox(width: MSpace.sm),
                        Expanded(
                          child: action(
                            'Down',
                            proto.ClaudeAction.down,
                            icon: Icons.keyboard_arrow_down,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: MSpace.sm),
                  SizedBox(
                    height: 56,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: action(
                            'Stop',
                            proto.ClaudeAction.interrupt,
                            icon: Icons.stop,
                            tint: MColors.claude,
                          ),
                        ),
                        const SizedBox(width: MSpace.sm),
                        Expanded(
                          child: action(
                            'Mode',
                            proto.ClaudeAction.cycleMode,
                            icon: Icons.swap_horiz,
                          ),
                        ),
                        const SizedBox(width: MSpace.sm),
                        Expanded(
                          child: action(
                            'Pg up',
                            proto.ClaudeAction.scrollUp,
                            icon: Icons.vertical_align_top,
                          ),
                        ),
                        const SizedBox(width: MSpace.sm),
                        Expanded(
                          child: action(
                            'Pg dn',
                            proto.ClaudeAction.scrollDown,
                            icon: Icons.vertical_align_bottom,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: MSpace.md),
                  Text(
                    'Mode switches Claude Code between normal, auto-accept '
                    'and plan. Each button brings the Claude window to '
                    'the front on the PC first.',
                    style: MType.caption,
                  ),
                ],
              ],
            ),
          ),
          // The prompt box stays above the keyboard.
          Padding(
            padding: const EdgeInsets.fromLTRB(
              MSpace.lg,
              0,
              MSpace.lg,
              MSpace.md,
            ),
            child: Container(
              decoration: const BoxDecoration(
                color: MColors.surface,
                border: Border.fromBorderSide(
                  BorderSide(color: MColors.border),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _prompt,
                      minLines: 1,
                      maxLines: 5,
                      enabled: current != null,
                      style: MType.bodyStrong,
                      textInputAction: TextInputAction.newline,
                      decoration: InputDecoration(
                        hintText: current == null
                            ? 'No Claude window open'
                            : 'Ask Claude… (or use your keyboard mic)',
                        hintStyle: MType.readout,
                        filled: false,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        disabledBorder: InputBorder.none,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 56,
                    height: 52,
                    child: MKey(
                      icon: Icons.arrow_upward,
                      filled: true,
                      tint: MColors.claude,
                      semanticLabel: 'Send to Claude',
                      onTap: () => _send(windows),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    },
  );
}

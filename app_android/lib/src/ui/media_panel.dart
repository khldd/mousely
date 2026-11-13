import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mousely_protocol/mousely_protocol.dart' as proto;
import 'package:mousely_ui/mousely_ui.dart';

import '../connection.dart';
import 'keys.dart';

/// A TV-style remote for whatever is playing on the PC: YouTube, Netflix,
/// Spotify, VLC and most players.
class MediaPanel extends StatefulWidget {
  const MediaPanel({required this.link, super.key});

  final MouselyLink link;

  @override
  State<MediaPanel> createState() => _MediaPanelState();
}

class _MediaPanelState extends State<MediaPanel> {
  double? _volumeOverride;
  Timer? _volumeSettle;

  MouselyLink get link => widget.link;

  @override
  void initState() {
    super.initState();
    link.addListener(_refresh);
  }

  @override
  void dispose() {
    link.removeListener(_refresh);
    _volumeSettle?.cancel();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  void _do(proto.RemoteAction action) => link.remote(action);

  @override
  Widget build(BuildContext context) {
    final state = link.hostState;
    final volume = _volumeOverride ?? state.volume;

    Widget key(
      String label,
      proto.RemoteAction action, {
      IconData? icon,
      bool filled = false,
      double iconSize = 22,
    }) => MKey(
      label: label,
      icon: icon,
      filled: filled,
      tint: filled ? MColors.accent : null,
      iconSize: iconSize,
      fontSize: 11,
      onTap: () => _do(action),
    );

    Widget row(List<Widget> children, {double height = 64}) => SizedBox(
      height: height,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const SizedBox(width: MSpace.sm),
            Expanded(child: children[i]),
          ],
        ],
      ),
    );

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        MSpace.lg,
        MSpace.sm,
        MSpace.lg,
        MSpace.xxl,
      ),
      children: [
        const PanelHeader(
          title: 'Media',
          status: 'YouTube · Netflix · Spotify · VLC',
        ),
        const SizedBox(height: MSpace.lg),
        // The transport: big play in the middle.
        SizedBox(
          height: 132,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: key(
                  'Prev',
                  proto.RemoteAction.previous,
                  icon: Icons.skip_previous,
                  iconSize: 30,
                ),
              ),
              const SizedBox(width: MSpace.sm),
              Expanded(
                flex: 2,
                child: key(
                  'Play / pause',
                  proto.RemoteAction.playPause,
                  icon: Icons.play_arrow,
                  filled: true,
                  iconSize: 48,
                ),
              ),
              const SizedBox(width: MSpace.sm),
              Expanded(
                child: key(
                  'Next',
                  proto.RemoteAction.next,
                  icon: Icons.skip_next,
                  iconSize: 30,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: MSpace.sm),
        row([
          key('-10 s', proto.RemoteAction.jumpBack, icon: Icons.replay_10),
          key('-5 s', proto.RemoteAction.seekBack, icon: Icons.fast_rewind),
          key('+5 s', proto.RemoteAction.seekForward, icon: Icons.fast_forward),
          key('+10 s', proto.RemoteAction.jumpForward, icon: Icons.forward_10),
        ]),
        const SizedBox(height: MSpace.xl),
        const MSectionLabel('Volume'),
        Container(
          height: 64,
          padding: const EdgeInsets.only(right: MSpace.lg),
          decoration: const BoxDecoration(
            color: MColors.surface,
            border: Border.fromBorderSide(BorderSide(color: MColors.border)),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 64,
                child: MKey(
                  icon: state.muted ? Icons.volume_off : Icons.volume_up,
                  tint: state.muted ? MColors.bad : null,
                  semanticLabel: state.muted ? 'Unmute' : 'Mute',
                  onTap: () => link.volume(proto.VolumeAction.toggleMute),
                ),
              ),
              Expanded(
                child: Slider(
                  value: volume.clamp(0.0, 1.0),
                  semanticFormatterCallback: (v) =>
                      'Volume ${(v * 100).round()}',
                  onChanged: (v) {
                    setState(() => _volumeOverride = v);
                    link.setVolumeLevel(v);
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
                width: 36,
                child: Text(
                  '${(volume * 100).round()}',
                  textAlign: TextAlign.right,
                  style: MType.numeric,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: MSpace.xl),
        const MSectionLabel('Screen'),
        row([
          key(
            'Fullscreen',
            proto.RemoteAction.fullscreen,
            icon: Icons.fullscreen,
          ),
          key(
            'Exit',
            proto.RemoteAction.exitFullscreen,
            icon: Icons.fullscreen_exit,
          ),
          key(
            'Captions',
            proto.RemoteAction.captions,
            icon: Icons.closed_caption_outlined,
          ),
        ]),
        const SizedBox(height: MSpace.sm),
        row([
          key(
            'Slower',
            proto.RemoteAction.slower,
            icon: Icons.slow_motion_video,
          ),
          key('Stop', proto.RemoteAction.stop, icon: Icons.stop),
          key('Faster', proto.RemoteAction.faster, icon: Icons.speed),
        ]),
        const SizedBox(height: MSpace.md),
        Text(
          'Seek, fullscreen, captions and speed go to the window in front on '
          'the PC. Play, pause and skip work in any player.',
          style: MType.caption,
        ),
      ],
    );
  }
}

import 'dart:async';
import 'dart:io';

import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

class InlineVideoPlayer extends StatefulWidget {
  const InlineVideoPlayer({
    super.key,
    required this.source,
    required this.play,
  });

  final bool play;

  final String source;

  @override
  State<InlineVideoPlayer> createState() => _InlineVideoPlayerState();
}

class _InlineVideoPlayerState extends State<InlineVideoPlayer> {
  Player? _player;
  VideoController? _controller;
  StreamSubscription<String>? _errors;
  bool _failed = false;
  double _aspectRatio = 16 / 9;
  double _previousVolume = 100;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  Future<void> _open() async {
    Player? attempt;
    try {
      final source = widget.source;
      final uri = Uri.tryParse(source);
      final remote =
          uri != null && (uri.isScheme('http') || uri.isScheme('https'));
      if (remote
          ? uri.host.isEmpty || uri.userInfo.isNotEmpty
          : !File(source).isAbsolute) {
        throw const FormatException('Invalid video source');
      }

      MediaKit.ensureInitialized();
      final player = Player(
        configuration: PlayerConfiguration(
          protocolWhitelist:
              remote ? const ['http', 'https', 'tcp', 'tls'] : const ['file'],
        ),
      );
      _player = attempt = player;
      _errors = player.stream.error.listen((_) => _fail(player));
      final controller = VideoController(player);
      _controller = controller;
      await player.open(
        Media(remote ? source : File(source).uri.toString()),
        play: widget.play,
      );
      if (_player != player) return;
      await controller.waitUntilFirstFrameRendered.timeout(
        const Duration(seconds: 30),
      );
      if (_player != player) return;
      final width = player.state.width ?? 0;
      final height = player.state.height ?? 0;
      setState(() {
        if (width > 0 && height > 0) _aspectRatio = width / height;
      });
    } catch (_) {
      _fail(attempt);
    }
  }

  void _fail(Player? player) {
    if (!mounted || player != _player) return;
    _release();
    setState(() => _failed = true);
  }

  void _release() {
    unawaited(_errors?.cancel());
    _errors = null;
    _controller = null;
    final player = _player;
    _player = null;
    unawaited(player?.dispose());
  }

  @override
  void dispose() {
    _release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .7,
        ),
        child: AspectRatio(
          aspectRatio: _aspectRatio,
          child: ColoredBox(
            color: Colors.black,
            child: switch (_controller) {
              final controller? => _video(controller),
              null when _failed => Center(
                  child: TextButton.icon(
                    style: TextButton.styleFrom(foregroundColor: Colors.white),
                    onPressed: () {
                      setState(() => _failed = false);
                      unawaited(_open());
                    },
                    icon: const Icon(Icons.refresh),
                    label: Text(LocaleKeys.button_retry.tr()),
                  ),
                ),
              null => const Center(
                  child: CircularProgressIndicator(color: Colors.white),
                ),
            },
          ),
        ),
      ),
    );
  }

  Widget _video(VideoController controller) {
    final player = controller.player;
    final mobile = MaterialVideoControlsThemeData(
      visibleOnMount: true,
      primaryButtonBar: const [MaterialPlayOrPauseButton(iconSize: 48)],
      bottomButtonBar: [
        const Expanded(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: MaterialPositionIndicator(),
          ),
        ),
        StreamBuilder<double>(
          stream: player.stream.volume,
          initialData: player.state.volume,
          builder: (context, snapshot) {
            final volume = snapshot.requireData;
            return IconButton(
              color: Colors.white,
              icon: Icon(volume == 0 ? Icons.volume_off : Icons.volume_up),
              onPressed: () {
                if (volume > 0) _previousVolume = volume;
                unawaited(player.setVolume(volume == 0 ? _previousVolume : 0));
              },
            );
          },
        ),
        const MaterialFullscreenButton(),
      ],
      volumeGesture: true,
      initialVolume: player.state.volume / 100,
      onVolumeChanged: (value) => player.setVolume(value * 100),
    );
    const desktop = MaterialDesktopVideoControlsThemeData(
      visibleOnMount: true,
      playAndPauseOnTap: true,
      modifyVolumeOnScroll: false,
      bottomButtonBarMargin: EdgeInsets.symmetric(horizontal: 4),
      bottomButtonBar: [
        MaterialDesktopPlayOrPauseButton(),
        MaterialDesktopVolumeButton(sliderWidth: 68),
        Expanded(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: MaterialDesktopPositionIndicator(),
          ),
        ),
        MaterialDesktopFullscreenButton(),
      ],
    );
    return MaterialVideoControlsTheme(
      normal: mobile,
      fullscreen: mobile,
      child: MaterialDesktopVideoControlsTheme(
        normal: desktop,
        fullscreen: desktop,
        child: Video(controller: controller),
      ),
    );
  }
}

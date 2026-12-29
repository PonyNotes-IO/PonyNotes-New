import 'dart:async';
import 'dart:typed_data';

import 'package:appflowy/plugins/knowledge_base/knowledge_base_service.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_style.dart';
import 'package:appflowy/shared/af_icon_button.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import 'knowledge_audio_source_io.dart'
    if (dart.library.html) 'knowledge_audio_source_web.dart';

class KnowledgeAudioPlayer extends StatefulWidget {
  const KnowledgeAudioPlayer({
    super.key,
    required this.extension,
    required this.load,
    this.createPlayer,
  });

  static const extensions = {
    'mp3',
    'wav',
    'm4a',
    'flac',
    'ogg',
    'aac',
    'opus',
    'oga',
    'aif',
    'aiff',
    'wma',
    'weba',
    'amr',
  };
  final String extension;
  final Future<Uint8List> Function() load;
  final Player Function()? createPlayer;

  @override
  State<KnowledgeAudioPlayer> createState() => _KnowledgeAudioPlayerState();
}

class _KnowledgeAudioPlayerState extends State<KnowledgeAudioPlayer> {
  Player? _player;
  Future<void> Function()? _release;
  final _listeners = <StreamSubscription<Object?>>[];
  bool _loading = false;
  bool _failed = false;
  double? _dragPosition;

  void _refresh(Object? _) {
    if (mounted) setState(() {});
  }

  void _fail() {
    if (mounted && !_failed) {
      setState(() {
        _failed = true;
        _dragPosition = null;
      });
      unawaited(_closePlayer());
    }
  }

  Future<void> _toggle() async {
    if (_loading) return;
    final current = _player;
    if (current != null) {
      try {
        if (current.state.completed) {
          await current.seek(Duration.zero);
          if (mounted && identical(_player, current)) await current.play();
        } else {
          await current.playOrPause();
        }
      } catch (_) {
        _fail();
      }
      return;
    }

    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final bytes = await widget.load();
      if (!mounted) return;
      if (bytes.isEmpty) throw StateError('Empty audio');
      final source = await openAudioSource(bytes, widget.extension);
      if (!mounted) {
        await source.release();
        return;
      }
      _release = source.release;
      if (widget.createPlayer == null) MediaKit.ensureInitialized();
      final player = _player = widget.createPlayer?.call() ?? Player();
      _listeners.addAll([
        player.stream.playing.listen(_refresh),
        player.stream.completed.listen(_refresh),
        player.stream.position.listen(_refresh),
        player.stream.duration.listen(_refresh),
        player.stream.error.listen((_) => _fail()),
      ]);
      await player.open(Media(source.uri));
    } catch (_) {
      _fail();
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _seek(double milliseconds) async {
    final player = _player;
    if (player == null) return;
    try {
      await player.seek(Duration(milliseconds: milliseconds.round()));
    } catch (_) {
      _fail();
    } finally {
      if (mounted) setState(() => _dragPosition = null);
    }
  }

  Future<void> _closePlayer() async {
    final player = _player;
    final release = _release;
    final listeners = _listeners.toList();
    _player = null;
    _release = null;
    _listeners.clear();
    try {
      await Future.wait(listeners.map((listener) => listener.cancel()));
      await player?.dispose();
    } finally {
      try {
        await release?.call();
      } catch (_) {
        // A closing OS media handle may still own the temporary file.
      }
    }
  }

  @override
  void dispose() {
    unawaited(_closePlayer());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = KnowledgeBaseStyle.of(context);
    final state = _player?.state;
    final playing = state?.playing == true;
    final completed = state?.completed == true;
    final duration = state?.duration ?? Duration.zero;
    final position = completed ? duration : state?.position ?? Duration.zero;
    final maximum = duration.inMilliseconds.toDouble();
    final value = (_dragPosition ?? position.inMilliseconds.toDouble())
        .clamp(0.0, maximum);
    final time = Duration(milliseconds: value.round());
    final action = _failed
        ? kbText(context, '重试播放', 'Retry playback')
        : playing
            ? kbText(context, '暂停', 'Pause')
            : completed
                ? kbText(context, '重播', 'Replay')
                : kbText(context, '播放', 'Play');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            AFIconButton.filled(
              tooltip: _loading
                  ? kbText(context, '正在加载音频', 'Loading audio')
                  : action,
              onPressed: _loading ? null : _toggle,
              style: IconButton.styleFrom(
                backgroundColor: style.fill,
                foregroundColor: style.primary,
              ),
              icon: _loading
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(
                      playing
                          ? Icons.pause_rounded
                          : completed
                              ? Icons.replay_rounded
                              : Icons.play_arrow_rounded,
                    ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3,
                  activeTrackColor: style.accent,
                  thumbColor: style.accent,
                  overlayColor: style.accent.withValues(alpha: .12),
                ),
                child: Slider(
                  value: value,
                  max: maximum > 0 ? maximum : 1,
                  onChanged: _loading || maximum <= 0
                      ? null
                      : (value) => setState(() => _dragPosition = value),
                  onChangeEnd: _seek,
                  semanticFormatterCallback: (value) => kbText(
                    context,
                    '播放进度 ${_clock(Duration(milliseconds: value.round()))}',
                    'Playback position ${_clock(Duration(milliseconds: value.round()))}',
                  ),
                ),
              ),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(left: 52, top: 2, right: 12),
          child: Text(
            _loading
                ? kbText(context, '正在加载音频…', 'Loading audio…')
                : '${_clock(time)} / ${maximum > 0 ? _clock(duration) : '–:––'}',
            style: style.label.copyWith(color: style.secondary),
          ),
        ),
        if (_failed)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Semantics(
              liveRegion: true,
              child: Text(
                kbText(
                  context,
                  '无法播放原音频。请重试，或下载后播放。',
                  'Could not play the original audio. Retry or download it.',
                ),
                style: style.label
                    .copyWith(color: Theme.of(context).colorScheme.error),
              ),
            ),
          ),
      ],
    );
  }
}

String _clock(Duration time) {
  final minutes = time.inMinutes;
  final seconds = (time.inSeconds % 60).toString().padLeft(2, '0');
  return '$minutes:$seconds';
}

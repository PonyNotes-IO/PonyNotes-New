import 'dart:io';

import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:appflowy/plugins/document/application/document_bloc.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/file/file_block_component.dart';
import 'package:appflowy/plugins/file_library/application/local_cloud_copies.dart';
import 'package:appflowy/shared/af_user_profile_extension.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:appflowy/workspace/application/settings/application_data_storage.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

import 'inline_video_player.dart';

const videoExtensions = [
  'mp4',
  'mov',
  'avi',
  'webm',
  'mkv',
  'flv',
  'mpeg',
  'm4v',
  'h264',
  'wmv',
  '3gp',
];

bool isVideoSourceUrl(String value) {
  final uri = Uri.tryParse(value);
  return uri != null &&
      (uri.isScheme('https') || uri.isScheme('http')) &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty;
}

class VideoAttachment extends StatefulWidget {
  const VideoAttachment({super.key, required this.url, required this.type});

  final String url;
  final FileUrlType type;

  @override
  State<VideoAttachment> createState() => _VideoAttachmentState();
}

class _VideoAttachmentState extends State<VideoAttachment> {
  late Future<String?> _source = _resolve();
  bool _play = false;

  Future<String?> _resolve() async {
    final url = widget.url;
    switch (widget.type) {
      case FileUrlType.local:
        final root = await getIt<ApplicationDataStorage>().getPath();
        if (!p.equals(p.dirname(p.normalize(url)), p.join(root, 'files')) ||
            !await File(url).exists()) {
          throw const FormatException('Invalid local attachment');
        }
        return url;
      case FileUrlType.network:
        if (!isVideoSourceUrl(url)) throw const FormatException();
        return _play ? url : null;
      case FileUrlType.cloud:
        final uri = Uri.parse(url);
        if (!LocalCloudCopies.isCloudObject(uri)) throw const FormatException();
        final copy = await LocalCloudCopies.find(uri);
        if (copy != null) return copy.path;
        if (!mounted) return null;
        final profile = context.read<DocumentBloc>().state.userProfilePB;
        final token = profile?.authorizationAccessToken;
        if (profile == null || token == null || token.isEmpty) {
          throw StateError('Missing attachment credentials');
        }
        final cache = DefaultCacheManager();
        final key = '${profile.id}:$url';
        // Don't download multi-GB attachments just because a document opened.
        if (!_play) {
          final cached = await cache.getFileFromCache(key);
          return cached?.file.path;
        }
        final file = await cache.getSingleFile(
          url,
          key: key,
          headers: {'Authorization': 'Bearer $token'},
        );
        return file.path;
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<String?>(
        future: _source,
        builder: (context, snapshot) {
          final source = snapshot.data;
          if (source != null) {
            return InlineVideoPlayer(
              key: ValueKey(source),
              source: source,
              play: _play,
            );
          }
          return AspectRatio(
            aspectRatio: 16 / 9,
            child: ColoredBox(
              color: Colors.black,
              child: Center(
                child: snapshot.connectionState != ConnectionState.done
                    ? const CircularProgressIndicator(color: Colors.white)
                    : IconButton(
                        color: Colors.white,
                        iconSize: 48,
                        tooltip: (snapshot.hasError
                                ? LocaleKeys.button_retry
                                : LocaleKeys.document_plugins_video_label)
                            .tr(),
                        icon: Icon(
                          snapshot.hasError
                              ? Icons.refresh
                              : Icons.play_circle_outline,
                        ),
                        onPressed: () => setState(() {
                          _play = true;
                          _source = _resolve();
                        }),
                      ),
              ),
            ),
          );
        },
      );
}

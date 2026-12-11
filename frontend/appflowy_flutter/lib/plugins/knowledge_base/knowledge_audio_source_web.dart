// ignore: deprecated_member_use, avoid_web_libraries_in_flutter
import 'dart:html' as html;
import 'dart:typed_data';

Future<({String uri, Future<void> Function() release})> openAudioSource(
  Uint8List bytes,
  String extension,
) async {
  final type = switch (extension) {
    'mp3' => 'audio/mpeg',
    'm4a' => 'audio/mp4',
    _ => 'audio/$extension',
  };
  final uri = html.Url.createObjectUrlFromBlob(html.Blob([bytes], type));
  return (uri: uri, release: () async => html.Url.revokeObjectUrl(uri));
}

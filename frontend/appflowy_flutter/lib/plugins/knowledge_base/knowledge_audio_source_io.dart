import 'dart:io';
import 'dart:typed_data';

Future<({String uri, Future<void> Function() release})> openAudioSource(
  Uint8List bytes,
  String extension,
) async {
  final directory = await Directory.systemTemp.createTemp('ponynotes-audio-');
  final file = File('${directory.path}/audio.$extension');
  Future<void> release() => directory.delete(recursive: true);
  try {
    await file.writeAsBytes(bytes);
    return (uri: file.uri.toString(), release: release);
  } catch (_) {
    await release();
    rethrow;
  }
}

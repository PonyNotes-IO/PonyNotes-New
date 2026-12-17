import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:appflowy/startup/tasks/webview2_task.dart';
import 'package:flutter/foundation.dart' show compute, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../application/agent_artifact_preview.dart';

class AgentOfficePreview extends StatefulWidget {
  const AgentOfficePreview({
    super.key,
    required File this.file,
    required this.extension,
    required this.fallback,
  }) : bytes = null;

  const AgentOfficePreview.memory({
    super.key,
    required Uint8List this.bytes,
    required this.extension,
    required this.fallback,
  }) : file = null;

  final File? file;
  final Uint8List? bytes;
  final String extension;
  final Widget fallback;

  @override
  State<AgentOfficePreview> createState() => _AgentOfficePreviewState();
}

class _AgentOfficePreviewState extends State<AgentOfficePreview> {
  late final _data = widget.bytes == null
      ? readFormattedOffice(widget.file!, widget.extension)
      : compute(prepareFormattedOffice, (widget.bytes!, widget.extension));
  late final _page = _loadViewer(widget.extension, _canvas);
  late final _canvas =
      Theme.of(context).brightness == Brightness.dark ? '#202225' : '#edf0f3';
  Timer? _deadline;
  bool _started = false;
  bool _ready = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _deadline = Timer(const Duration(seconds: 15), _fail);
  }

  void _fail() {
    if (!mounted || _ready || _failed) return;
    _deadline?.cancel();
    setState(() => _failed = true);
  }

  Future<void> _render(InAppWebViewController controller, String data) async {
    if (_started || !mounted || _failed) return;
    _started = true;
    try {
      const chunkSize = 1024 * 1024;
      final language = Localizations.localeOf(context).languageCode;
      for (var offset = 0; offset < data.length; offset += chunkSize) {
        final part =
            data.substring(offset, min(data.length, offset + chunkSize));
        if (await controller.evaluateJavascript(
              source: 'window.ponyOffice.append(${jsonEncode(part)})',
            ) !=
            true) {
          _fail();
          return;
        }
        if (!mounted || _failed) return;
      }
      final result = await controller.callAsyncJavaScript(
        functionBody:
            'return await window.ponyOffice.render(extension, language);',
        arguments: {'extension': widget.extension, 'language': language},
      );
      if (!mounted || _failed) return;
      if (result?.value == true) {
        _deadline?.cancel();
        setState(() => _ready = true);
      } else {
        _fail();
      }
    } catch (_) {
      _fail();
    }
  }

  @override
  void dispose() {
    _deadline?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final webViewAvailable = !kIsWeb &&
        (Platform.isWindows ||
            Platform.isMacOS ||
            Platform.isAndroid ||
            Platform.isIOS);
    if (!webViewAvailable || _failed) return widget.fallback;
    return FutureBuilder<String?>(
      future: _data,
      builder: (context, data) {
        if (data.hasError) {
          if (widget.bytes != null) return widget.fallback;
          return _OfficeMessage(
            data.error is FormatException
                ? (data.error! as FormatException).message
                : '无法读取 Office 预览，请打开原文件',
          );
        }
        if (data.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final bytes = data.data;
        if (bytes == null) return widget.fallback;
        return FutureBuilder<String>(
          future: _page,
          builder: (context, page) {
            if (page.hasError) return widget.fallback;
            if (!page.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            return Stack(
              fit: StackFit.expand,
              children: [
                IgnorePointer(
                  ignoring: !_ready,
                  child: InAppWebView(
                    initialData: InAppWebViewInitialData(data: page.data!),
                    initialSettings: InAppWebViewSettings(
                      useShouldOverrideUrlLoading: true,
                      allowFileAccess: false,
                      allowContentAccess: false,
                    ),
                    webViewEnvironment: sharedWebViewEnvironment,
                    onLoadStop: (controller, _) => _render(controller, bytes),
                    onReceivedError: (_, request, __) {
                      if (request.isForMainFrame == true) _fail();
                    },
                    shouldOverrideUrlLoading: (_, action) async {
                      final url = action.request.url;
                      return !_started &&
                              (url?.toString() == 'about:blank' ||
                                  url?.scheme == 'data')
                          ? NavigationActionPolicy.ALLOW
                          : NavigationActionPolicy.CANCEL;
                    },
                  ),
                ),
                if (!_ready)
                  ColoredBox(
                    color: Theme.of(context).colorScheme.surface,
                    child: const Center(child: CircularProgressIndicator()),
                  ),
              ],
            );
          },
        );
      },
    );
  }
}

class _OfficeMessage extends StatelessWidget {
  const _OfficeMessage(this.message);
  final String message;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(message, textAlign: TextAlign.center),
        ),
      );
}

Future<String> _loadViewer(String extension, String canvas) async {
  const directory = 'assets/office_preview';
  final nonce =
      base64Encode(List.generate(18, (_) => _secureRandom.nextInt(256)));
  final scripts = [
    if (artifactOfficeExtensions.contains(extension)) 'jszip.min.js',
    ...switch (extension) {
      '.docx' => ['docx-preview.min.js'],
      '.xlsx' || '.csv' || '.tsv' => ['xlsx.mini.min.js', 'xlsx-render.js'],
      '.pptx' => ['pptx-to-html.js'],
      _ => throw ArgumentError.value(extension),
    },
  ];
  final template = await rootBundle.loadString('$directory/viewer.html');
  final assets = await Future.wait([
    for (final script in scripts) rootBundle.load('$directory/$script'),
  ]);
  return template
      .replaceAll('{{nonce}}', nonce)
      .replaceAll('{{canvas}}', canvas)
      .replaceFirst(
        '{{scripts}}',
        assets.map((script) {
          final data = base64Encode(
            script.buffer
                .asUint8List(script.offsetInBytes, script.lengthInBytes),
          );
          return '<script nonce="$nonce" src="data:text/javascript;charset=utf-8;base64,$data"></script>';
        }).join('\n'),
      );
}

final _secureRandom = Random.secure();

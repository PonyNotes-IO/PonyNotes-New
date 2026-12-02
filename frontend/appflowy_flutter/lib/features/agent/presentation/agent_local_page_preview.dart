import 'dart:async';
import 'dart:io';

import 'package:appflowy/startup/tasks/webview2_task.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../application/agent_artifact_preview.dart';

class AgentLocalPagePreview extends StatefulWidget {
  const AgentLocalPagePreview({
    super.key,
    required this.file,
    required this.extension,
    required this.fallback,
  });

  final File file;
  final String extension;
  final Widget fallback;

  static bool get available =>
      InAppWebViewPlatform.instance != null &&
      ((Platform.isWindows && sharedWebViewEnvironment != null) ||
          Platform.isMacOS ||
          Platform.isAndroid ||
          Platform.isIOS);

  @override
  State<AgentLocalPagePreview> createState() => _AgentLocalPagePreviewState();
}

class _AgentLocalPagePreviewState extends State<AgentLocalPagePreview> {
  late final _page = readArtifactPage(widget.file, widget.extension);
  Timer? _deadline;
  bool _loaded = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _deadline = Timer(const Duration(seconds: 10), _fail);
  }

  void _fail() {
    if (!mounted || _failed) return;
    _deadline?.cancel();
    setState(() => _failed = true);
  }

  @override
  void dispose() {
    _deadline?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) return widget.fallback;
    return FutureBuilder<String?>(
      future: _page,
      builder: (context, snapshot) {
        const loading = Center(child: CircularProgressIndicator());
        if (snapshot.connectionState != ConnectionState.done) return loading;
        final page = snapshot.data;
        if (page == null) {
          _deadline?.cancel();
          return widget.fallback;
        }
        return Stack(
          fit: StackFit.expand,
          children: [
            InAppWebView(
              initialData: InAppWebViewInitialData(data: page),
              initialSettings: InAppWebViewSettings(
                javaScriptEnabled: false,
                useShouldOverrideUrlLoading: true,
                allowFileAccess: false,
                allowContentAccess: false,
                blockNetworkLoads: true,
                disableContextMenu: true,
              ),
              webViewEnvironment: sharedWebViewEnvironment,
              shouldOverrideUrlLoading: (_, action) async {
                final url = action.request.url;
                return !_loaded &&
                        (url?.toString() == 'about:blank' ||
                            url?.scheme == 'data')
                    ? NavigationActionPolicy.ALLOW
                    : NavigationActionPolicy.CANCEL;
              },
              onCreateWindow: (_, __) async => false,
              onLoadStop: (_, __) {
                if (!mounted || _loaded || _failed) return;
                _deadline?.cancel();
                setState(() => _loaded = true);
              },
              onReceivedError: (_, request, __) {
                if (request.isForMainFrame == true) _fail();
              },
            ),
            if (!_loaded)
              ColoredBox(
                color: Theme.of(context).colorScheme.surface,
                child: loading,
              ),
          ],
        );
      },
    );
  }
}

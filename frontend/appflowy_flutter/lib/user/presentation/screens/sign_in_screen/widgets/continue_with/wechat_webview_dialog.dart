import 'dart:async';
import 'dart:math';

import 'package:appflowy/shared/af_icon_button.dart';
import 'package:appflowy_backend/log.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:appflowy/startup/tasks/webview2_task.dart';
import 'package:flowy_infra_ui/flowy_infra_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// 弹窗内嵌 WebView 完成微信扫码登录（桌面端）
Future<String?> showWeChatWebViewDialog(BuildContext context) {
  // 生成随机 state，防止重放
  final state = DateTime.now().microsecondsSinceEpoch.toString() +
      Random().nextInt(100000).toString();
  const appId = 'wxf2bf9058a11e9e14';
  const redirectUri = 'https://www.xiaomabiji.com/wechat/callback/';

  final url = Uri.https(
    'open.weixin.qq.com',
    '/connect/qrconnect',
    <String, String>{
      'appid': appId,
      'redirect_uri': redirectUri,
      'response_type': 'code',
      'scope': 'snsapi_login',
      'state': state,
    },
  ).replace(fragment: 'wechat_redirect').toString();

  return showDialog<String>(
    context: context,
    barrierDismissible: true,
    builder: (_) => _WeChatWebViewDialog(
      authUrl: url,
      state: state,
    ),
  );
}

class _WeChatWebViewDialog extends StatefulWidget {
  const _WeChatWebViewDialog({
    required this.authUrl,
    required this.state,
  });

  final String authUrl;
  final String state;

  @override
  State<_WeChatWebViewDialog> createState() => _WeChatWebViewDialogState();
}

class _WeChatWebViewDialogState extends State<_WeChatWebViewDialog> {
  static const _loadTimeout = Duration(seconds: 20);

  InAppWebViewController? _controller;
  Timer? _loadTimer;
  bool _isLoading = true;
  bool _isDisposed = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _armLoadTimer();
  }

  @override
  void dispose() {
    _loadTimer?.cancel();
    // 修复：原实现无 dispose 方法，Dialog 关闭后原生 WebView 实例不被释放，
    // 在 macOS 上可能因 MethodChannel 残留消息 + webView weak 引用变 nil
    // 触发空指针崩溃。先解除引用，再延迟一帧销毁原生实例。
    _isDisposed = true;
    final controller = _controller;
    _controller = null;
    if (controller != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        try {
          controller.dispose();
        } catch (e) {
          Log.warn('[WeChatWebViewDialog] controller.dispose() failed: $e');
        }
      });
    }
    super.dispose();
  }

  void _armLoadTimer() {
    _loadTimer?.cancel();
    _loadTimer = Timer(_loadTimeout, () {
      if (!mounted || _isDisposed || !_isLoading) {
        return;
      }
      setState(() {
        _isLoading = false;
        _error = '二维码页面加载超时，请检查网络后重试';
      });
    });
  }

  void _finishLoading() {
    _loadTimer?.cancel();
    if (mounted && !_isDisposed && _isLoading) {
      setState(() => _isLoading = false);
    }
  }

  void _showError(String message) {
    _loadTimer?.cancel();
    if (mounted && !_isDisposed) {
      setState(() {
        _isLoading = false;
        _error = message;
      });
    }
  }

  void _retry() {
    if (!mounted || _isDisposed) {
      return;
    }
    setState(() {
      _isLoading = true;
      _error = null;
    });
    _armLoadTimer();
    _controller?.loadUrl(
      urlRequest: URLRequest(url: WebUri(widget.authUrl)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final backgroundColor = isDark ? const Color(0xFF191919) : Colors.white;
    final viewport = MediaQuery.sizeOf(context);
    final webViewWidth = min(520.0, max(220.0, viewport.width - 80));
    final webViewHeight = min(600.0, max(240.0, viewport.height - 180));
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      backgroundColor: backgroundColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
      ),
      contentPadding: EdgeInsets.zero,
      content: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: SizedBox(
            width: webViewWidth,
            height: webViewHeight,
            child: Column(
              children: [
                _buildHeader(theme),
                const Divider(height: 1),
                Expanded(
                  child: Stack(
                    children: [
                      InAppWebView(
                        initialUrlRequest: URLRequest(url: WebUri(widget.authUrl)),
                        initialSettings: InAppWebViewSettings(
                          transparentBackground: true,
                          mediaPlaybackRequiresUserGesture: false,
                          javaScriptEnabled: true,
                          supportZoom: false,
                          useShouldOverrideUrlLoading: true,
                          useOnLoadResource: true,
                          domStorageEnabled: true,
                          databaseEnabled: true,
                          thirdPartyCookiesEnabled: true,
                        ),
                        webViewEnvironment: sharedWebViewEnvironment,
                        onWebViewCreated: (c) {
                          if (!_isDisposed) {
                            _controller = c;
                          }
                        },
                        onLoadStop: (_, __) {
                          _finishLoading();
                        },
                        onLoadStart: (_, __) {
                          _armLoadTimer();
                          if (mounted && !_isDisposed) {
                            setState(() {
                              _isLoading = true;
                              _error = null;
                            });
                          }
                        },
                        onProgressChanged: (_, progress) {
                          if (progress >= 80) {
                            _finishLoading();
                          }
                        },
                        onLoadResource: (_, resource) {
                          final resourceUrl = resource.url?.toString() ?? '';
                          if (resourceUrl.contains('/connect/qrcode/')) {
                            _finishLoading();
                          }
                        },
                        onReceivedError: (controller, request, error) {
                          Log.error(
                            'WeChat WebView received error: ${error.description}, url: ${request.url}',
                          );
                          if (request.isForMainFrame != false) {
                            _showError('网络连接失败，请检查网络后重试');
                          }
                        },
                        onReceivedHttpError:
                            (controller, request, errorResponse) {
                          final statusCode = errorResponse.statusCode ?? 0;
                          Log.error(
                            'WeChat WebView HTTP error: $statusCode ${errorResponse.reasonPhrase}',
                          );
                          if (request.isForMainFrame != false &&
                              statusCode >= 400) {
                            _showError('页面加载失败 (HTTP $statusCode)');
                          }
                        },
                        shouldOverrideUrlLoading: (controller, action) async {
                          try {
                            final uri = action.request.url;
                            if (uri == null) {
                              return NavigationActionPolicy.ALLOW;
                            }

                            final uriString = uri.toString();
                            final isCallback = uriString.contains('wechat/callback') ||
                                uriString.startsWith('ponynotes://');
                            if (!isCallback) {
                              return NavigationActionPolicy.ALLOW;
                            }

                            final code = uri.queryParameters['code'];
                            final state = uri.queryParameters['state'];
                            final hasValidCode = code != null && code.isNotEmpty;

                            if (hasValidCode && state == widget.state) {
                              if (mounted) {
                                Navigator.of(context).pop(code);
                              }
                              return NavigationActionPolicy.CANCEL;
                            }

                            return NavigationActionPolicy.ALLOW;
                          } catch (e) {
                            Log.error('WeChat WebView shouldOverrideUrlLoading error: $e');
                            return NavigationActionPolicy.ALLOW;
                          }
                        },
                      ),
                      if (_isLoading) const _LoadingMask(),
                      if (_error != null)
                        Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _error ?? '',
                                style: TextStyle(color: theme.textColorScheme.primary),
                              ),
                              const SizedBox(height: 12),
                              TextButton(
                                style: TextButton.styleFrom(
                                  foregroundColor: theme.textColorScheme.primary,
                                ),
                                onPressed: _retry,
                                child: const Text('重试'),
                              )
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(AppFlowyThemeData theme) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Text(
            '微信扫码登录',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: theme.textColorScheme.primary,
            ),
          ),
          const Spacer(),
          AFIconButton(
            icon: Icon(Icons.close, color: theme.textColorScheme.secondary),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
        ],
      ),
    );
  }
}

class _LoadingMask extends StatelessWidget {
  const _LoadingMask();

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.black.withOpacity(0.04),
      child: const Center(
        child: SizedBox(
          width: 36,
          height: 36,
          child: CircularProgressIndicator(strokeWidth: 3),
        ),
      ),
    );
  }
}

import 'dart:convert';
import 'dart:js_interop';
import 'dart:ui' as ui;
import 'dart:ui_web' as web;

import 'package:appflowy/plugins/document/presentation/published_editor.dart';
import 'package:appflowy/workspace/application/settings/appearance/base_appearance.dart';
import 'package:appflowy/workspace/application/settings/appearance/desktop_appearance.dart';
import 'package:flowy_infra/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/date_symbol_data_local.dart';

@JS('ponyShareAssets')
external _ShareAssets? get _assets;

extension type _ShareAssets(JSObject _) implements JSObject {
  external String get extraGlyphs;
  external int get fallbackPageShift;
  external JSArray<JSString?> get fallbackFonts;
}

@JS('ponyShareGridRendered')
external void _rendered(int id);

@JS('ponyShareLoadFailed')
external void _loadFailed();

@JS('ponyShareOpenAsset')
external void _openAsset(String url, bool image);

@JS('ponyShareMediaPreview')
external void _mediaPreview(JSObject host, String url);

Widget _preview(String url, bool video) {
  final player = HtmlElementView.fromTagName(
    key: ValueKey(url),
    tagName: 'div',
    onElementCreated: (host) => _mediaPreview(host as JSObject, url),
  );
  return video
      ? AspectRatio(aspectRatio: 16 / 9, child: player)
      : SizedBox(height: 54, width: double.infinity, child: player);
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('zh_CN');
  runWidget(const _PublishedPage());
}

// The JS host calls addView after runApp. Window resizes must not recreate the
// document, its scroll position, or the user's current month and image.
class _PublishedPage extends StatefulWidget {
  const _PublishedPage();

  @override
  State<_PublishedPage> createState() => _PublishedPageState();
}

class _PublishedPageState extends State<_PublishedPage>
    with WidgetsBindingObserver {
  late final SemanticsHandle _semantics;
  Widget? _page;

  @override
  void initState() {
    super.initState();
    _semantics = SemanticsBinding.instance.ensureSemantics();
    WidgetsBinding.instance.addObserver(this);
    didChangeMetrics();
  }

  @override
  void didChangeMetrics() {
    final views = WidgetsBinding.instance.platformDispatcher.views;
    if (views.isEmpty) return;
    WidgetsBinding.instance.removeObserver(this);
    _mount(views.single);
  }

  Future<void> _mount(ui.FlutterView view) async {
    try {
      final data = (web.views.getInitialData(view.viewId) as JSString).toDart;
      final snapshot = jsonDecode(data) as Map<String, dynamic>;
      final families = ['SourceHanSansCN'];
      if (_assets case final assets?) {
        final extra = base64Decode(assets.extraGlyphs);
        final shift = assets.fallbackPageShift;
        final pages = <int>{};
        for (final code in data.runes) {
          if ((code >> 3) < extra.length &&
              (extra[code >> 3] & (1 << (code & 7))) != 0) {
            pages.add(code >> shift);
          }
        }
        if (pages.isNotEmpty) {
          final files = assets.fallbackFonts.toDart;
          await Future.wait(pages.map((page) async {
            final family = 'ShareHan$page';
            families.add(family);
            final bytes = await rootBundle.load(files[page]!.toDart);
            await ui.loadFontFromList(
              bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
              fontFamily: family,
            );
          }));
        }
      }
      if (!mounted) return;
      final theme = DesktopAppearance().getThemeData(
        AppTheme.fallback,
        Brightness.light,
        defaultFontFamily,
        builtInCodeFontFamily,
      );
      final page = View(
        view: view,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme.copyWith(
            textTheme: theme.textTheme.apply(fontFamilyFallback: families),
            primaryTextTheme:
                theme.primaryTextTheme.apply(fontFamilyFallback: families),
          ),
          title: snapshot['page_title'] as String,
          locale: const Locale('zh', 'CN'),
          supportedLocales: const [Locale('zh', 'CN')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Material(
            child: PublishedEditor(
              document: snapshot['document'] as Map<String, dynamic>,
              onOpenAsset: (url, image) => _openAsset(url, image),
              mediaPreview: _preview,
            ),
          ),
        ),
      );
      setState(() => _page = page);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _rendered(view.viewId);
      });
    } catch (_) {
      _loadFailed();
      rethrow;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _semantics.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      ViewCollection(views: [if (_page != null) _page!]);
}

import 'dart:convert';

import 'package:appflowy/core/config/kv.dart';
import 'package:appflowy/core/config/kv_keys.dart';
import 'package:appflowy_backend/log.dart';
import 'package:get_it/get_it.dart';
import 'package:synchronized/synchronized.dart';

class ExpandedViewsCache {
  ExpandedViewsCache._();

  static final instance = ExpandedViewsCache._();

  final _cache = <String, bool>{};
  final _writeLock = Lock();
  Future<void>? _initialization;

  Future<void> initialize() => _initialization ??= _load();

  Future<void> _load() async {
    try {
      final value = await GetIt.I<KeyValueStorage>().get(KVKeys.expandedViews);
      final decoded = value == null ? null : jsonDecode(value);
      if (decoded is Map) {
        for (final entry in decoded.entries) {
          _cache[entry.key.toString()] = entry.value == true;
        }
      }
    } catch (e) {
      Log.error('ExpandedViewsCache: 初始化失败', e);
    }
  }

  bool isExpanded(String viewId, {bool defaultValue = false}) =>
      _cache[viewId] ?? defaultValue;

  Future<void> setExpanded(String viewId, bool expanded) =>
      setExpandedBatch([viewId], expanded);

  Future<void> setExpandedBatch(List<String> viewIds, bool expanded) async {
    await initialize();
    for (final viewId in viewIds) {
      _cache[viewId] = expanded;
    }

    await _writeLock.synchronized(() async {
      try {
        await GetIt.I<KeyValueStorage>().set(
          KVKeys.expandedViews,
          jsonEncode(_cache),
        );
      } catch (e) {
        Log.error('ExpandedViewsCache: 保存失败', e);
      }
    });
  }

  Future<void> reload() => _writeLock.synchronized(() async {
        await initialize();
        _cache.clear();
        _initialization = null;
        await initialize();
      });
}

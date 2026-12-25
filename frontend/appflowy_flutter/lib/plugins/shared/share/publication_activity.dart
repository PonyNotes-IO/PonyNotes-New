import 'dart:convert';

import 'package:appflowy/core/config/kv.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:appflowy/user/application/user_service.dart';
import 'package:appflowy/workspace/application/view/view_publish_service.dart';
import 'package:appflowy/workspace/application/view/view_service.dart';
import 'package:appflowy/workspace/presentation/panels/publish_notifier.dart';
import 'package:appflowy_backend/log.dart';
import 'package:appflowy_backend/protobuf/flowy-error/errors.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/protobuf.dart';
import 'package:appflowy_result/appflowy_result.dart';
import 'package:flutter/foundation.dart';

const _rejection = '发布审核未通过';

// Keep only the server's public moderation message, not transport diagnostics.
FlowyError publicationError(Object error) {
  if (error is! FlowyError) return FlowyError();
  final start = error.msg.indexOf('发布审核');
  if (start < 0) return FlowyError(code: error.code);
  return FlowyError(
    code: error.code,
    msg: error.msg.substring(start).split('. request_id:').first.trim(),
  );
}

List<String> publicationRisks(String? message) {
  if (message == null || !message.startsWith(_rejection)) return const [];
  final details = message
      .substring(_rejection.length)
      .replaceFirst(RegExp(r'^\s*[：:]?\s*'), '');
  if (details.isEmpty) return const ['内容未通过平台审核，请检查后重试'];
  return const LineSplitter()
      .convert(details)
      .where((line) => line.trim().isNotEmpty)
      .toSet()
      .toList();
}

class PublicationRecord {
  const PublicationRecord({
    required this.viewId,
    required this.title,
    required this.publishName,
    required this.timestamp,
    required this.reviewing,
    this.reviewFailure,
  });

  final String viewId;
  final String title;
  final String publishName;
  final int timestamp;
  final bool reviewing;
  final String? reviewFailure;

  String? get reviewDetails {
    final reasons = publicationRisks(reviewFailure);
    return reasons.isEmpty ? reviewFailure : reasons.join('\n');
  }
}

/// Cloud returns only live pages. Keep withdrawals and failed reviews per
/// account on this device; in-flight reviews are shared but never persisted.
class PublicationActivity extends ChangeNotifier {
  PublicationActivity._();
  static final instance = PublicationActivity._();

  final _pending = <(String, String), PublicationRecord>{};
  final _revoking = <(String, String)>{};
  final _history = <String, Map<String, PublicationRecord>>{};
  final _keys = <String, String>{};

  Iterable<PublicationRecord> records(String workspaceId) sync* {
    for (final entry in _pending.entries) {
      if (entry.key.$1 == workspaceId) yield entry.value;
    }
    for (final record
        in _history[workspaceId]?.values ?? const <PublicationRecord>[]) {
      if (!reviewing(workspaceId, record.viewId)) yield record;
    }
  }

  bool reviewing(String workspaceId, String id) =>
      _pending.containsKey((workspaceId, id));
  bool revoking(String workspaceId, String id) =>
      _revoking.contains((workspaceId, id));

  String? reviewFailure(String workspaceId, String id) =>
      reviewing(workspaceId, id) ? null : _history[workspaceId]?[id]?.reviewFailure;

  Future<void> restore(String workspaceId) async {
    if (workspaceId.isEmpty || !getIt.isRegistered<KeyValueStorage>()) return;
    final profile =
        (await UserBackendService.getCurrentUserProfile()).toNullable();
    if (profile == null) return;
    // Keep the existing key so previously withdrawn pages stay visible.
    final key = 'withdrawn-publications/${profile.id}/$workspaceId';
    if (_keys[workspaceId] == key) return;
    final records = <String, PublicationRecord>{};
    try {
      final stored = await getIt<KeyValueStorage>().get(key);
      if (stored != null) {
        for (final item in jsonDecode(stored) as List) {
          if (item case [
            String id,
            String title,
            String name,
            int timestamp,
            ...,
          ]) {
            records[id] = PublicationRecord(
              viewId: id,
              title: title,
              publishName: name,
              timestamp: timestamp,
              reviewing: false,
              reviewFailure: switch (item) {
                [_, _, _, _, String reason] => reason,
                _ => null,
              },
            );
          }
        }
      }
    } catch (error) {
      Log.warn('Could not load publication history: ${error.runtimeType}');
    }
    if (_keys[workspaceId] != key) {
      _keys[workspaceId] = key;
      _history[workspaceId] = records;
    }
  }

  Future<void> _save(String? key, Map<String, PublicationRecord> records) async {
    if (key == null) return;
    try {
      await getIt<KeyValueStorage>().set(
        key,
        jsonEncode([
          for (final row in records.values)
            [
              row.viewId,
              row.title,
              row.publishName,
              row.timestamp,
              if (row.reviewFailure case final reason?) reason,
            ],
        ]),
      );
    } catch (error) {
      // A local storage failure cannot reverse an accepted Cloud operation.
      Log.warn('Could not save publication history: ${error.runtimeType}');
    }
  }

  Future<void> publish({
    required String workspaceId,
    required ViewPB view,
    required String publishName,
    required List<String> selectedViewIds,
  }) async {
    final key = (workspaceId, view.id);
    if (_pending.containsKey(key) || _revoking.contains(key)) {
      throw FlowyError(msg: '正在处理发布请求');
    }
    final timestamp = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    _pending[key] = PublicationRecord(
      viewId: view.id,
      title: view.name,
      publishName: publishName,
      timestamp: timestamp,
      reviewing: true,
    );
    notifyListeners();
    try {
      await restore(workspaceId);
      // A review can outlive the dialog and even an account switch.
      final owner = _keys[workspaceId];
      final records = _history[workspaceId] ??= {};
      final result = await ViewBackendService.publish(
        view,
        name: publishName,
        selectedViewIds: selectedViewIds,
      );
      if (result.isFailure) {
        final error = result.getFailure();
        final message = publicationError(error).msg;
        if (message.isNotEmpty) {
          records[view.id] = PublicationRecord(
            viewId: view.id,
            title: view.name,
            publishName: publishName,
            timestamp: timestamp,
            reviewing: false,
            reviewFailure: message,
          );
          await _save(owner, records);
        }
        throw error;
      }
      if (records.remove(view.id) != null) await _save(owner, records);
      if (_keys[workspaceId] == owner) {
        ViewPublishService().markViewAsPublished(view.id);
        PublishRefresh.ping();
      }
    } finally {
      _pending.remove(key);
      notifyListeners();
    }
  }

  Future<void> revoke({
    required String workspaceId,
    required ViewPB view,
    required String publishName,
    required int timestamp,
  }) async {
    final key = (workspaceId, view.id);
    if (_pending.containsKey(key) || !_revoking.add(key)) {
      throw FlowyError(msg: '正在处理发布请求');
    }
    notifyListeners();
    try {
      await restore(workspaceId);
      final owner = _keys[workspaceId];
      final records = _history[workspaceId] ??= {};
      await ViewBackendService.unpublish(view).getOrThrow();
      records[view.id] = PublicationRecord(
        viewId: view.id,
        title: view.name,
        publishName: publishName,
        timestamp: timestamp,
        reviewing: false,
      );
      await _save(owner, records);
      if (_keys[workspaceId] == owner) {
        ViewPublishService().markViewAsUnpublished(view.id);
        PublishRefresh.ping();
      }
    } finally {
      _revoking.remove(key);
      notifyListeners();
    }
  }
}

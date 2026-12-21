import 'dart:async';

import 'package:appflowy/plugins/knowledge_base/knowledge_base_service.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

class KnowledgeBaseCubit extends Cubit<AsyncSnapshot<List<KnowledgeBase>>> {
  KnowledgeBaseCubit(this.service) : super(const AsyncSnapshot.nothing());

  final KnowledgeBaseService service;
  final dataSourceBaseId = ValueNotifier<String?>(null);
  final newDocumentBaseId = ValueNotifier<String?>(null);
  final documentChanges = ValueNotifier<(String, int)?>(null);
  ({String base, Set<String> ids, DateTime until})? _upload;

  void markUploaded(String base, Set<String> ids) {
    _upload = (
      base: base,
      ids: ids,
      until: DateTime.now().add(const Duration(seconds: 10))
    );
  }

  Set<String> takeUploaded(String base) {
    final upload = _upload;
    if (upload == null || upload.base != base) return const {};
    _upload = null;
    return upload.until.isAfter(DateTime.now()) ? upload.ids : const {};
  }

  int _documentChange = 0;
  int _request = 0;
  bool _workspaceScoped = false;
  String? _workspaceId;
  String? get workspaceId => _workspaceId;
  bool _loadRequested = false;

  void setWorkspace(String? workspaceId) {
    if (_workspaceScoped && _workspaceId == workspaceId) return;
    _workspaceScoped = true;
    _workspaceId = workspaceId;
    invalidateAccess();
  }

  void invalidateAccess() {
    ++_request;
    dataSourceBaseId.value = null;
    newDocumentBaseId.value = null;
    documentChanges.value = null;
    _upload = null;
    emit(const AsyncSnapshot.nothing());
    if (_loadRequested) unawaited(load());
  }

  void refreshDocuments(String baseId) {
    documentChanges.value = (baseId, ++_documentChange);
  }

  void ensureLoaded() {
    if (state.connectionState == ConnectionState.none) unawaited(load());
  }

  Future<void> load({String? action, Map<String, dynamic>? payload}) async {
    _loadRequested = true;
    final workspaceId = _workspaceId;
    if (_workspaceScoped && workspaceId == null) return;
    if (_workspaceScoped &&
        action != null &&
        payload?['workspace_id'] != workspaceId) {
      return;
    }
    final request = ++_request;
    // Keep the current list mounted until the refresh succeeds or fails.
    if (!state.hasData) emit(const AsyncSnapshot.waiting());
    try {
      if (action != null) await service.post(action, payload!);
      if (isClosed || request != _request) return;
      final bases = await service.bases(workspaceId: workspaceId);
      if (!isClosed && request == _request) {
        emit(AsyncSnapshot.withData(ConnectionState.done, bases));
      }
    } catch (error, stack) {
      if (!isClosed && request == _request) {
        emit(AsyncSnapshot.withError(ConnectionState.done, error, stack));
      }
    }
  }

  @override
  Future<void> close() {
    dataSourceBaseId.dispose();
    newDocumentBaseId.dispose();
    documentChanges.dispose();
    service.close();
    return super.close();
  }
}

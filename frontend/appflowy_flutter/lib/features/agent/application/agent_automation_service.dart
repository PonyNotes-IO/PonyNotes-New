import 'dart:convert';

import 'package:appflowy/features/ai_internal/application/ai_provider_config.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'agent_automation.dart';
import 'agent_internal_service.dart';
import 'agent_error.dart';

/// Thin client for the Cloud automation proxy. Cloud owns the WeKnora session
/// and the model credentials, so the client only ever sees workspace-scoped
/// automation records.
class AgentAutomationService {
  AgentAutomationService({
    http.Client? client,
    Future<AgentCloudAccount> Function()? account,
  })  : _client = client,
        _account = account ?? AgentCloudAccount.current;

  static final createdInWorkspace = ValueNotifier<String?>(null);

  static Map<String, dynamic> modelBody(AiProviderConfig config) => {
        'model_name': config.modelName,
        'is_internal': config.isInternal,
        'base_url': config.baseUrl,
        'api_key': config.apiKey,
        'supports_reasoning': config.supportsReasoning,
        if (config.customModelId.isNotEmpty)
          'custom_model_id': config.customModelId,
      };

  final http.Client? _client;
  final Future<AgentCloudAccount> Function() _account;

  Future<List<AgentAutomation>> list(String workspace) async {
    final data = await _send('GET', workspace, '');
    final items = data['automations'];
    if (items is! List) return const [];
    return items
        .whereType<Map>()
        .map(AgentAutomation.fromJson)
        .toList(growable: false);
  }

  Future<AgentAutomation> detail(String workspace, String id) async {
    final data = await _send('GET', workspace, '/${Uri.encodeComponent(id)}');
    return AgentAutomation.fromJson(Map.from(data['automation'] as Map));
  }

  Future<AgentAutomation> create(
    String workspace,
    Map<String, dynamic> body,
  ) async {
    final data = await _send('POST', workspace, '', body);
    final automation =
        AgentAutomation.fromJson(Map.from(data['automation'] as Map));
    notifyCreated(workspace);
    return automation;
  }

  static void notifyCreated(String workspace) {
    createdInWorkspace.value = workspace;
    createdInWorkspace.value = null;
  }

  Future<AgentAutomation> update(
    String workspace,
    String id,
    Map<String, dynamic> body,
  ) async {
    final data = await _send(
      'PUT',
      workspace,
      '/${Uri.encodeComponent(id)}',
      body,
    );
    return AgentAutomation.fromJson(Map.from(data['automation'] as Map));
  }

  Future<void> remove(String workspace, String id) =>
      _send('DELETE', workspace, '/${Uri.encodeComponent(id)}');

  /// Pause, resume and "run now" all return upstream envelopes whose shape
  /// differs per action; callers reload the list instead of reading them.
  Future<void> control(String workspace, String id, String action) async {
    await _send('POST', workspace, '/${Uri.encodeComponent(id)}/$action');
  }

  Future<({List<AgentAutomationRun> items, int? total})> runs(
    String workspace,
    String id, {
    int page = 1,
    int pageSize = 20,
  }) async {
    final data = await _send(
      'GET',
      workspace,
      '/${Uri.encodeComponent(id)}/runs?page=$page&page_size=$pageSize',
    );
    final items = data['runs'];
    return (
      items: items is List
          ? items
              .whereType<Map>()
              .map(AgentAutomationRun.fromJson)
              .toList(growable: false)
          : const <AgentAutomationRun>[],
      total: (data['total'] as num?)?.toInt(),
    );
  }

  Future<void> cancelRun(String workspace, String runId) => _send(
        'POST',
        workspace,
        '/runs/${Uri.encodeComponent(runId)}/cancel',
      );

  /// Returns the next three scheduled times, already rendered by WeKnora.
  Future<List<String>> validateTrigger(
    String workspace,
    Map<String, dynamic> trigger,
  ) async {
    final data = await _send(
      'POST',
      workspace,
      '/validate-trigger',
      {'trigger': trigger},
    );
    final items = data['next_runs'];
    if (items is! List) return const [];
    return items.whereType<String>().toList(growable: false);
  }

  Future<Map<String, dynamic>> _send(
    String method,
    String workspace,
    String suffix, [
    Map<String, dynamic>? body,
  ]) async {
    final account = await _account();
    final base = account.baseUrl.replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.parse(
      '$base/api/ai/agent/automations/${Uri.encodeComponent(workspace)}$suffix',
    );
    final request = http.Request(method, uri)..followRedirects = false;
    request.headers['Authorization'] = 'Bearer ${account.accessToken}';
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    final client = _client ?? http.Client();
    try {
      final response =
          await http.Response.fromStream(await client.send(request))
              .timeout(const Duration(seconds: 60));
      final text = utf8.decode(response.bodyBytes);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        checkAgentResponse(response.statusCode, text);
      }
      if (response.statusCode == 204 || text.trim().isEmpty) {
        return const {};
      }
      return Map<String, dynamic>.from(jsonDecode(text) as Map);
    } finally {
      if (_client == null) client.close();
    }
  }
}

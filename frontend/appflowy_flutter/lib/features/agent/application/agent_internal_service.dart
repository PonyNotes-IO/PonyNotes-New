import 'dart:convert';

import 'package:appflowy/ai/service/credit_usage.dart';
import 'package:appflowy/features/ai_internal/application/ai_provider_config.dart';
import 'package:appflowy/env/cloud_env.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:appflowy/user/application/user_service.dart';
import 'package:appflowy_backend/dispatch/dispatch.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'agent_credits.dart';
import 'agent_error.dart';

class AgentCloudAccount {
  const AgentCloudAccount({
    required this.baseUrl,
    required this.accessToken,
    required this.userId,
  });
  final String baseUrl;
  final String accessToken;
  final String userId;
  String get selectionKey => 'ponynotes.agent.model.$baseUrl|$userId';
  String collaborativeSelectionKey(String workspaceId) =>
      '$selectionKey.shared|$workspaceId';
  String get customSelectionKey => '$selectionKey.custom';

  static Future<AgentCloudAccount> current() async {
    if (!getIt.isRegistered<AppFlowyCloudSharedEnv>() ||
        !getIt<AppFlowyCloudSharedEnv>()
            .authenticatorType
            .isAppFlowyCloudEnabled) {
      throw StateError('请先登录后使用内部模型');
    }
    final config = (await UserEventGetCloudConfig().send())
        .fold((value) => value, (error) => throw StateError('请先登录后使用内部模型'));
    final profile = (await UserBackendService.getCurrentUserProfile())
        .fold((value) => value, (error) => throw StateError('请先登录后使用内部模型'));
    var token = profile.token.trim();
    if (token.startsWith('{')) {
      token = (jsonDecode(token) as Map<String, dynamic>)['access_token']
              as String? ??
          '';
    }
    if (config.serverUrl.isEmpty || token.isEmpty) {
      throw StateError('请先登录后使用内部模型');
    }
    return AgentCloudAccount(
      baseUrl: config.serverUrl.replaceAll(RegExp(r'/+$'), ''),
      accessToken: token,
      userId: profile.id.toString(),
    );
  }
}

class AgentInternalService {
  AgentInternalService({
    http.Client? client,
    Future<AgentCloudAccount> Function()? account,
  })  : _client = client,
        _account = account ?? AgentCloudAccount.current;
  final http.Client? _client;
  final Future<AgentCloudAccount> Function() _account;
  static const _secure = FlutterSecureStorage();
  static const _customModelPrefix = 'custom:';
  DateTime? _expiresAt;
  bool get sessionNeedsRefresh =>
      _expiresAt == null ||
      DateTime.now().add(const Duration(minutes: 5)).isAfter(_expiresAt!);

  // Ad hoc macOS builds cannot access the data protection keychain.
  static bool _missingKeychainEntitlement(PlatformException error) =>
      error.code == 'Unexpected security result code' &&
      error.details == -34018;

  Future<Map<String, dynamic>> _request(
    String path, {
    bool post = false,
    AgentCloudAccount? account,
    String? method,
    Map<String, dynamic>? body,
  }) async {
    account ??= await _account();
    final client = _client ?? http.Client();
    try {
      final uri = Uri.parse(
        '${account.baseUrl}${path.startsWith('/') ? path : '/api/ai/agent/$path'}',
      );
      final request = http.Request(method ?? (post ? 'POST' : 'GET'), uri);
      request.headers['Authorization'] = 'Bearer ${account.accessToken}';
      if (body != null) {
        request.headers['Content-Type'] = 'application/json';
        request.body = jsonEncode(body);
      }
      final pending = client.send(request).then(http.Response.fromStream);
      final response = await pending.timeout(const Duration(seconds: 90));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        checkAgentResponse(
          response.statusCode,
          utf8.decode(response.bodyBytes),
        );
      }
      if (response.statusCode == 204) return {};
      final result =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      if (result['code'] != null && result['code'] != 0) {
        throw StateError(
          (result['message'] ?? result['msg']) as String? ?? '内部模型请求失败',
        );
      }
      return result;
    } finally {
      if (_client == null) client.close();
    }
  }

  Future<List<AiProviderConfig>> models({AgentCloudAccount? account}) async {
    final body = await _request('models', account: account);
    return (body['data'] as List)
        .map(
          (dynamic value) => AiProviderConfig(
            modelName: value['id'] as String,
            displayName: value['name'] as String? ?? '',
            supportsReasoning: value['supports_reasoning'] as bool? ??
                {'deepseek-chat', 'qwen3-vl-plus', 'doubao'}
                    .contains(value['id']),
            providerName: value['provider_name'] as String? ?? '',
            upstreamModel: value['upstream_model'] as String? ?? '',
            reasoningModel: value['reasoning_model'] as String? ?? '',
            supportsVision: value['supports_vision'] == true,
            isInternal: true,
          ),
        )
        .toList();
  }

  Future<AiProviderConfig> preferred({
    List<AiProviderConfig>? available,
    String? workspaceId,
    bool collaborative = false,
  }) async {
    if (collaborative && workspaceId == null) throw StateError('请先打开工作区');
    // Existing custom endpoints keep working without a cloud account.
    AgentCloudAccount account;
    try {
      account = await _account();
    } catch (_) {
      if (!collaborative &&
          (!getIt.isRegistered<AppFlowyCloudSharedEnv>() ||
              !getIt<AppFlowyCloudSharedEnv>()
                  .authenticatorType
                  .isAppFlowyCloudEnabled)) {
        final custom = await const AiProviderConfigStorage().load();
        if (custom.isComplete) return custom;
      }
      rethrow;
    }
    final prefs = await SharedPreferences.getInstance();
    final model = prefs.getString(collaborative
        ? account.collaborativeSelectionKey(workspaceId!)
        : account.selectionKey);
    if (model != null && !model.startsWith(_customModelPrefix)) {
      available ??= await models(account: account);
      if (available.isEmpty) throw StateError('暂无可用内部模型，请联系管理员');
      return available.where((value) => value.modelName == model).firstOrNull ??
          available.first;
    }
    Map<String, dynamic>? legacySelection;
    if (model == null && !collaborative) {
      try {
        final raw = await _secure.read(key: account.customSelectionKey);
        if (raw != null) {
          legacySelection = jsonDecode(raw) as Map<String, dynamic>;
        }
      } on PlatformException catch (e) {
        if (!_missingKeychainEntitlement(e)) rethrow;
      }
    }
    final legacyCustomId = legacySelection?['customModelId'] as String?;
    final customModelId =
        model?.substring(_customModelPrefix.length) ?? legacyCustomId;
    if (customModelId != null) {
      workspaceId ??= (await UserBackendService.getCurrentWorkspace())
          .fold((value) => value.id, (_) => throw StateError('无法读取工作区'));
      final models = await customModels(workspaceId!, personal: !collaborative);
      final match = models
          .where((m) => m['id'] == '$_customModelPrefix$customModelId')
          .firstOrNull;
      if (match != null) return customConfig(match);
      available ??= await this.models(account: account);
      if (available.isEmpty) throw StateError('所选模型已删除或无权使用，请重新选择');
      return available.first;
    }
    if (legacySelection != null) {
      final config = AiProviderConfig(
        baseUrl: legacySelection['baseUrl'] as String,
        modelName: legacySelection['modelName'] as String,
        apiKey: legacySelection['apiKey'] as String,
        supportsReasoning: legacySelection['supportsReasoning'] == true,
        creatorName: legacySelection['creatorName'] as String? ?? '',
      );
      if (config.isComplete) return config;
    }
    available ??= await models(account: account);
    if (available.isEmpty) throw StateError('暂无可用内部模型，请联系管理员');
    return available.first;
  }

  Future<void> select(
    AiProviderConfig config, {
    String? collaborativeWorkspaceId,
  }) async {
    if (collaborativeWorkspaceId != null &&
        !config.isInternal &&
        config.customModelId.isEmpty) {
      throw StateError('协作对话仅可使用平台模型或工作区主人共享的模型');
    }
    if (config.isInternal || config.customModelId.isNotEmpty) {
      final account = await _account();
      final prefs = await SharedPreferences.getInstance();
      final selection = config.isInternal
          ? config.modelName
          : '$_customModelPrefix${config.customModelId}';
      await prefs.setString(
        collaborativeWorkspaceId == null
            ? account.selectionKey
            : account.collaborativeSelectionKey(collaborativeWorkspaceId),
        selection,
      );
      return;
    }

    AgentCloudAccount? account;
    try {
      account = await _account();
    } catch (_) {
      if (getIt.isRegistered<AppFlowyCloudSharedEnv>() &&
          getIt<AppFlowyCloudSharedEnv>()
              .authenticatorType
              .isAppFlowyCloudEnabled) {
        rethrow;
      }
    }
    await const AiProviderConfigStorage().save(config);
    if (account == null) return;

    final prefs = await SharedPreferences.getInstance();
    await _secure.write(
      key: account.customSelectionKey,
      value: jsonEncode({
        'baseUrl': config.baseUrl,
        'modelName': config.modelName,
        'apiKey': config.apiKey,
        'supportsReasoning': config.supportsReasoning,
        'creatorName': config.creatorName,
      }),
    );
    await prefs.remove(account.selectionKey);
  }

  Future<Map<String, dynamic>> customCatalog(
    String workspaceId, {
    bool personal = false,
  }) =>
      _request('/api/ai/agent/custom-models/$workspaceId?personal=$personal');

  Future<List<Map<String, dynamic>>> customModels(
    String workspaceId, {
    bool personal = false,
  }) async =>
      [
        for (final model
            in (await customCatalog(workspaceId, personal: personal))['models']
                as List)
          Map<String, dynamic>.from(model as Map),
      ];

  Future<String> saveCustomModel(
    String workspaceId,
    Map<String, dynamic> model, {
    String? id,
  }) async {
    final response = await _request(
      '/api/ai/agent/custom-models/$workspaceId${id == null ? '' : '/${id.replaceFirst('custom:', '')}'}',
      method: id == null ? 'POST' : 'PUT',
      body: model,
    );
    return response['id'] as String;
  }

  Future<bool> testCustomModel(String workspaceId, String id) async {
    final path = Uri.encodeComponent(id.replaceFirst('custom:', ''));
    final result = await _request(
      '/api/ai/agent/custom-models/$workspaceId/$path/test',
      post: true,
    );
    return result['available'] as bool;
  }

  Future<void> deleteCustomModel(String workspaceId, String id) async {
    await _request(
      '/api/ai/agent/custom-models/$workspaceId/${id.replaceFirst('custom:', '')}',
      method: 'DELETE',
    );
  }

  static AiProviderConfig customConfig(Map<String, dynamic> model) {
    final parameters = model['parameters'] as Map? ?? {};
    return AiProviderConfig(
      customModelId: (model['id'] as String).replaceFirst('custom:', ''),
      workspaceId: model['workspace_id'] as String? ?? '',
      modelName: model['name'] as String,
      displayName: model['display_name'] as String? ?? '',
      creatorName: model['creator_name'] as String? ?? '',
      supportsReasoning: (parameters['spec'] as Map?)?['reasoning'] == true,
      supportsVision: parameters['supports_vision'] == true,
      baseUrl: parameters['base_url'] as String? ?? '',
    );
  }

  Future<List<AiProviderConfig>> legacyProfiles() async {
    final List<AiProviderConfig> profiles;
    try {
      profiles = await const AiProviderConfigStorage().loadProfiles();
    } on PlatformException catch (e) {
      if (!_missingKeychainEntitlement(e)) rethrow;
      return [];
    }
    if (profiles.isEmpty) return profiles;
    AgentCloudAccount account;
    try {
      account = await _account();
    } catch (_) {
      return profiles;
    }
    final prefs = await SharedPreferences.getInstance();
    const key = 'ponynotes.agent.legacy-profile-owner';
    final owner = prefs.getString(key);
    if (owner == null) await prefs.setString(key, account.selectionKey);
    final imported =
        prefs.getStringList('${account.selectionKey}.imported-profiles') ?? [];
    return owner == null || owner == account.selectionKey
        ? profiles
            .where((p) => !imported.contains('${p.baseUrl}|${p.modelName}'))
            .toList()
        : [];
  }

  Future<AiProviderConfig> runtimeConfig(AiProviderConfig model) async {
    if (!model.isInternal) return model;
    final account = await _account();
    final available = await models(account: account);
    final selected =
        available.where((value) => value.modelName == model.modelName);
    if (selected.isEmpty) throw StateError('所选内部模型已不可用，请重新选择');
    final session = await _request('session', post: true, account: account);
    final token = session['token'] as String;
    if (!token.startsWith('pn-agent-')) throw StateError('内部模型会话响应无效');
    _expiresAt =
        DateTime.now().add(Duration(seconds: session['expires_in'] as int));
    return selected.first.copyWith(
      baseUrl: '${account.baseUrl}/api/ai/agent',
      apiKey: token,
    );
  }

  Future<AgentCloudAccount> billingAccount() => _account();

  Future<Map<String, dynamic>> pilotBalance({
    String? workspace,
    AgentCloudAccount? account,
  }) =>
      _creditRead('balance', account, {
        if (workspace != null && workspace.isNotEmpty)
          'workspace_id': workspace,
      });

  Future<Map<String, dynamic>> pilotLedger({
    int? cursor,
    AgentCloudAccount? account,
  }) =>
      _creditRead('ledger', account, {
        if (cursor != null) 'cursor': cursor.toString(),
      });

  Future<CreditPage<AgentCreditCall, String>> pilotAgentUsage({
    required String workspace,
    String? cursor,
    AgentCloudAccount? account,
  }) async {
    final data = await _creditRead('agent-usage', account, {
      'workspace_id': workspace,
      if (cursor != null) 'cursor': cursor,
    });
    return CreditPage.agent(data, cursor);
  }

  Future<Map<String, dynamic>> _creditRead(
    String endpoint,
    AgentCloudAccount? account,
    Map<String, String> query,
  ) async {
    final uri = Uri(
      path: '/api/ai/credits/$endpoint',
      queryParameters: query.isEmpty ? null : query,
    );
    final response = await _request(uri.toString(), account: account)
        .timeout(const Duration(seconds: 5));
    return creditData(response);
  }

  Future<AgentCredits> credits({
    AiProviderConfig? model,
    String? workspace,
  }) async {
    final query = Uri(
      queryParameters: {
        if (model != null) 'model': model.modelName,
        if (workspace != null) 'workspace_id': workspace,
      },
    ).query;
    final body = await _request('usage${query.isEmpty ? '' : '?$query'}');
    final remaining = body['remaining'];
    if (body['unit'] == 'CREDITS') {
      final value = creditAmount(remaining);
      if (value == null) throw const FormatException('测试积分余额响应无效');
      return AgentCredits(usd: 0, serverCredits: num.parse(value));
    }
    if (body['unit'] == 'AI_CALLS' && remaining is int && remaining >= 0) {
      return AgentCredits(
        usd: 0,
        remainingCalls: remaining,
        unlimited: body['unlimited'] == true,
      );
    }
    final rate = body['credits_per_usd'];
    if (body['unit'] != 'USD' ||
        remaining is! num ||
        !remaining.isFinite ||
        rate is! num ||
        !rate.isFinite ||
        rate <= 0) {
      throw const FormatException('内部积分余额响应无效');
    }
    return AgentCredits(
      usd: remaining.toDouble(),
      serverCredits: remaining * rate,
      unlimited: body['unlimited'] == true,
    );
  }

  Future<void> revoke(AiProviderConfig? config) async {
    if (config == null || !config.isInternal || config.apiKey.isEmpty) return;
    final client = _client ?? http.Client();
    try {
      final response = await client.delete(
        Uri.parse('${config.baseUrl}/session'),
        headers: {'Authorization': 'Bearer ${config.apiKey}'},
      ).timeout(const Duration(seconds: 10));
      if (response.statusCode != 204) throw StateError('内部模型会话撤销失败');
    } finally {
      if (_client == null) client.close();
    }
  }
}

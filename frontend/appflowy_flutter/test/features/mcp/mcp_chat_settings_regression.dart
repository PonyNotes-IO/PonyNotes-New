part of 'mcp_expansion_backend_test.dart';

void registerChatSettingsRegression(
  McpTools tools,
  String Function() workspace,
  Future<String> Function(String) document,
) {
  Future<Map> settingsError({String? chatId, String? value}) async {
    final result = await tools.executeTool('ai_chat_action', {
      'workspace_id': workspace(),
      'action': 'get_settings',
      if (chatId != null) 'chat_id': chatId,
      'request': {if (value != null) 'value': value},
    });
    expect(result.isError, isTrue);
    return jsonDecode((result.content.single as TextContent).text)['error'] as Map;
  }

  test('empty chat settings requests explain how to select a chat', () async {
    final error = await settingsError();
    expect(error['code'], 'precondition_failed');
    expect(error['message'], contains('chat_id'));
  });

  test('top-level chat ID is scoped and conflicting targets are rejected', () async {
    final page = await document('Chat target validation');
    final wrongLayout = await settingsError(chatId: page);
    expect(wrongLayout['code'], 'invalid_params');
    expect(wrongLayout['message'], contains('不是聊天页面'));
    final conflict = await settingsError(chatId: page, value: 'other');
    expect(conflict['code'], 'invalid_params');
    expect(conflict['message'], contains('不一致'));
  });
}

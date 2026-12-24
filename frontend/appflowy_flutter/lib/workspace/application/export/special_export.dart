import 'dart:async';
import 'dart:convert';

import 'package:appflowy/plugins/ai_chat/application/chat_message_listener.dart';
import 'package:appflowy/plugins/handwriting_saber/presentation/handwriting_export_action.dart';
import 'package:appflowy/plugins/whiteboard/application/whiteboard_data_service.dart';
import 'package:appflowy/workspace/application/settings/share/export_service.dart';
import 'package:appflowy/workspace/application/view/view_ext.dart';
import 'package:appflowy_backend/dispatch/dispatch.dart';
import 'package:appflowy_backend/protobuf/flowy-ai/entities.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:fixnum/fixnum.dart';

String? specialExtension(ViewPB view) => switch (view.layout) {
      ViewLayoutPB.Document when isHandwritingNote(view) =>
        HandwritingExportAction.ponynhwExtension,
      ViewLayoutPB.Whiteboard => '.ponynotes',
      ViewLayoutPB.Chat => '.md',
      _ when view.layout.isDatabaseView => '.csv',
      _ => null,
    };

Future<List<int>> exportSpecial(ViewPB view, void Function(String) warn) async {
  switch (specialExtension(view)) {
    case HandwritingExportAction.ponynhwExtension:
      return HandwritingExportAction.exportPonynhw(view);
    case '.ponynotes':
      return WhiteboardDataService().exportPonyNotes(view.id);
    case '.csv':
      final result = await BackendExportService.exportDatabaseAsCSV(view.id);
      final data = result.fold(
        (csv) => csv.data,
        (error) => throw StateError(error.msg),
      );
      if (data.isEmpty) throw StateError('CSV 内容为空');
      return utf8.encode('\uFEFF$data');
    case '.md':
      final messages = await _chatHistory(view.id, warn);
      final markdown = StringBuffer('# ${view.nameOrDefault}\n');
      for (final message in messages.reversed) {
        final role = switch (message.authorType.toInt()) {
          1 => '用户',
          2 => '系统',
          3 => 'AI',
          _ => message.authorId,
        };
        markdown.writeln('\n## $role\n\n${message.content}');
      }
      return utf8.encode(markdown.toString());
    default:
      throw UnsupportedError('不支持的导出类型: ${view.layout}');
  }
}

// The dispatch result is the local snapshot. Cloud history arrives separately
// on the chat notification stream, after Rust has updated its cache.
Future<List<ChatMessagePB>> _chatHistory(
  String id,
  void Function(String) warn,
) async {
  final listener = ChatMessageListener(chatId: id);
  final messages = <Int64, ChatMessagePB>{};
  void add(ChatMessageListPB page) {
    for (final item in page.messages) {
      messages[item.messageId] = item;
    }
  }

  try {
    // SQLite treats zero as unlimited; PostgreSQL returns just the total.
    var limit = Int64.ZERO;
    while (true) {
      final response = Completer<ChatMessageListPB>();
      listener.start(
        latestMessageCallback: (page) {
          if (!response.isCompleted) response.complete(page);
        },
      );
      final local = await AIEventLoadNextMessage(
        LoadNextChatMessagePB(chatId: id, limit: limit),
      ).send();
      local.fold(add, (error) => throw StateError(error.msg));
      final remote = await response.future.timeout(const Duration(seconds: 8));
      add(remote);
      if (!remote.hasMore && remote.total.toInt() <= remote.messages.length) {
        break;
      }
      if (limit != Int64.ZERO || remote.total <= Int64.ZERO) {
        warn('云端对话未全部同步，仅导出已获取的消息');
        break;
      }
      limit = remote.total;
    }
  } on TimeoutException {
    warn('无法确认云端对话是否完整，仅导出本地消息');
  } finally {
    await listener.stop();
  }
  return messages.values.toList()
    ..sort((a, b) {
      final time = b.createdAt.compareTo(a.createdAt);
      return time == 0 ? b.messageId.compareTo(a.messageId) : time;
    });
}

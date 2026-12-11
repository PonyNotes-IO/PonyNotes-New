import 'dart:convert';

import 'package:appflowy_backend/protobuf/flowy-user/protobuf.dart';

class ReminderMetaKeys {
  static String includeTime = "include_time";
  static String blockId = "block_id";
  static String rowId = "row_id";
  static String createdAt = "created_at";
  static String isArchived = "is_archived";
  static String date = "date";
  static String notificationType = "notification_type";
  static String isRecurring = "is_recurring";
  static String recurrenceInstanceId = "recurrence_instance_id";
  // For system notifications
  static String workspaceId = "workspace_id";
  static String removedMemberUid = "removed_member_uid";
}

enum ReminderType {
  past,
  today,
  other,
}

extension ReminderExtension on ReminderPB {
  bool? get includeTime {
    final String? includeTimeStr = meta[ReminderMetaKeys.includeTime];

    return includeTimeStr != null ? includeTimeStr == true.toString() : null;
  }

  String? get blockId => meta[ReminderMetaKeys.blockId];

  String? get rowId => meta[ReminderMetaKeys.rowId];

  int? get createdAt {
    final t = meta[ReminderMetaKeys.createdAt];
    return t != null ? int.tryParse(t) : null;
  }

  bool get isArchived {
    final t = meta[ReminderMetaKeys.isArchived];
    return t != null ? t == true.toString() : false;
  }

  DateTime? get date {
    final t = meta[ReminderMetaKeys.date];
    return t != null ? DateTime.fromMillisecondsSinceEpoch(int.parse(t)) : null;
  }

  ReminderType get type {
    final date = this.date?.millisecondsSinceEpoch;

    if (date == null) {
      return ReminderType.other;
    }

    final now = DateTime.now().millisecondsSinceEpoch;

    if (date < now) {
      return ReminderType.past;
    }

    final difference = date - now;
    const oneDayInMilliseconds = 24 * 60 * 60 * 1000;

    if (difference < oneDayInMilliseconds) {
      return ReminderType.today;
    }

    return ReminderType.other;
  }

  /// Get notification type from meta, with fallback to message content analysis
  /// Returns null if type cannot be determined
  String? get notificationType {
    final typeStr = meta[ReminderMetaKeys.notificationType];
    if (typeStr != null && typeStr.isNotEmpty) {
      return typeStr;
    }
    
    // Fallback to message content analysis for backward compatibility
    if (message.contains('@')) {
      return 'mention';
    } else if (message.contains('剪藏') || message.contains('Clip')) {
      return 'clip';
    } else if (message.contains('提醒') || message.contains('Reminder')) {
      return 'reminder';
    } else {
      return 'system';
    }
  }

  /// Get workspace ID from system notification meta
  String? get workspaceId => meta[ReminderMetaKeys.workspaceId];

  String? get completedAutomationId {
    final type = meta['cloud_notification_type'];
    final payload = meta['payload'];
    if ((type != 'automation.succeeded' && type != 'automation.failed') ||
        payload == null ||
        objectId.isEmpty) {
      return null;
    }
    try {
      final data = jsonDecode(payload);
      final id = data is Map ? data['automation_id'] : null;
      return id is String && id.isNotEmpty ? id : null;
    } on FormatException {
      return null;
    }
  }

  /// Get removed member UID from system notification meta
  String? get removedMemberUid => meta[ReminderMetaKeys.removedMemberUid];

  /// Check if this is a workspace member removed notification
  bool get isWorkspaceMemberRemoved =>
      notificationType == 'workspace_member_removed';
}

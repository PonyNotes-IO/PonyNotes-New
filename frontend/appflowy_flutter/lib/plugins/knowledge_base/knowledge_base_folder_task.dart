class KnowledgeBaseFolderTag {
  const KnowledgeBaseFolderTag(this.id, this.name);

  factory KnowledgeBaseFolderTag.fromJson(Map<String, dynamic> json) =>
      KnowledgeBaseFolderTag(json['id'] as String, json['name'] as String);

  final String id;
  final String name;
}

class KnowledgeBaseFolderTask {
  KnowledgeBaseFolderTask.fromJson(Map<String, dynamic> json)
      : baseId = json['knowledge_base_id'] as String,
        id = json['id'] as String,
        name = json['name'] as String,
        status = json['status'] as String,
        requestId = json['request_id'] as String?,
        needsArchive = json['needs_archive'] == true,
        tagIds = (json['tag_ids'] as List? ?? const []).cast<String>(),
        entries = [
          for (final entry in (json['entries'] as List? ?? const [])
              .cast<Map<String, dynamic>>())
            KnowledgeBaseFolderTaskEntry.fromJson(entry),
        ];

  final String baseId;
  final String id;
  final String name;
  final String status;
  final String? requestId;
  final bool needsArchive;
  final List<String> tagIds;
  final List<KnowledgeBaseFolderTaskEntry> entries;

  bool get isPending => const {
        'pending',
        'queued',
        'processing',
        'running',
        'uploading',
        'importing',
        'finalizing',
        'retrying',
      }.contains(status);

  bool get canRetry =>
      !isPending &&
      (_failureStatuses.contains(status) ||
          entries.any((entry) => entry.isFailed));

  static const _failureStatuses = {
    'failed',
    'error',
    'partial_failure',
    'partial_failed',
    'partially_failed',
    'partial',
  };
}

class KnowledgeBaseFolderTaskEntry {
  KnowledgeBaseFolderTaskEntry.fromJson(Map<String, dynamic> json)
      : path = json['path'] as String,
        isDirectory = json['kind'] == 'directory',
        documentId = json['document_id'] as String?,
        status = json['status'] as String?,
        error = json['error'] as String?;

  final String path;
  final bool isDirectory;
  final String? documentId;
  final String? status;
  final String? error;

  bool get isFailed =>
      KnowledgeBaseFolderTask._failureStatuses.contains(status);
}

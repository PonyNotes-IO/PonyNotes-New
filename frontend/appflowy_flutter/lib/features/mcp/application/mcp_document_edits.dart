part of 'mcp_tools.dart';

// Leave room for the MCP envelope and the engine's untrusted-data header.
const _notePageBudget = 16000;
const _editRange = JsonObject(
  properties: {
    'start': JsonInteger(minimum: 0),
    'length': JsonInteger(minimum: 0),
  },
  required: ['start', 'length'],
  additionalProperties: false,
);
const _batchEdits = JsonArray(
  minItems: 1,
  maxItems: 50,
  items: JsonObject(
    properties: {
      'block_id': JsonString(),
      'expected_text': JsonString(description: '该块完整原文，不是选区文本'),
      'action':
          JsonString(enumValues: ['edit_text', 'format_text', 'convert_block']),
      'range': _editRange,
      'replacement_delta': JsonArray(items: JsonObject()),
      'attributes': JsonObject(),
      'target_type': JsonString(
        enumValues: [
          'paragraph',
          'heading1',
          'heading2',
          'heading3',
          'quote',
          'bulleted_list',
          'numbered_list',
          'todo_list',
        ],
      ),
    },
    required: ['block_id', 'expected_text', 'action'],
    additionalProperties: false,
  ),
);

int _textBoundary(String text, int end) =>
    end > 0 && end < text.length && (text.codeUnitAt(end) & 0xfc00) == 0xdc00
        ? end - 1
        : end;

bool _verifiedBlock(DocumentDataPB data, Node node, Delta delta) {
  final saved = data.blocks[node.id]?.toNode(meta: data.meta);
  return saved?.type == node.type &&
      const DeepCollectionEquality()
          .equals(saved?.delta?.toJson(), delta.toJson());
}

class DocumentEditPreview {
  const DocumentEditPreview._(
    this.pageId,
    this.summary,
    this.before,
    this.after,
  );

  final String pageId;
  final String summary;
  final Map<String, dynamic> before;
  final Map<String, dynamic> after;

  bool _matches(String page, Map<Node, Node> plan) {
    if (page != pageId || plan.length != before.length) return false;
    const equality = DeepCollectionEquality();
    return plan.entries.every(
      (entry) =>
          equality.equals(before[entry.key.id], _source(entry.key)) &&
          equality.equals(after[entry.key.id], entry.value.toJson()),
    );
  }

  static Map<String, dynamic> _source(Node node) =>
      {'type': node.type, 'data': node.attributes, 'path': node.path};
}

const _inlineStyles = {'bold', 'italic', 'underline', 'strikethrough', 'code'};
const _stringStyles = {'href', 'font_color', 'bg_color'};

Map<String, dynamic> _styles(Map raw) {
  final styles = <String, dynamic>{};
  for (final entry in raw.entries) {
    final key = entry.key;
    final value = entry.value;
    if (_inlineStyles.contains(key) && (value == null || value is bool)) {
      styles[key as String] = value == false ? null : value;
    } else if ((_stringStyles.contains(key) || key == 'background_color') &&
        (value == null || value is String)) {
      styles[key == 'background_color' ? 'bg_color' : key as String] = value;
    } else if (key == 'highlight' && (value == null || value is bool)) {
      styles['bg_color'] = value == true ? defaultMarkHighlightColor : null;
    } else {
      throw FormatException('格式属性或类型不支持：$key');
    }
  }
  return styles;
}

extension McpDocumentEdits on McpTools {
  CallToolResult _richTextPage(
    Node node,
    Delta delta,
    Map<String, dynamic> args,
  ) {
    final text = delta.toPlainText();
    final offset = _intArg(args, 'offset', 0, 0, text.length);
    if (_textBoundary(text, offset) != offset) {
      throw const FormatException('起点拆分了字符');
    }
    final limit = _intArg(args, 'limit', 20000, 1, 20000);
    var end = _textBoundary(text, min(offset + limit, text.length));
    final attrs = McpTools.blockAttributes(node);
    while (true) {
      if (end == offset && offset < text.length) {
        throw const FormatException('无法完整读取字符，请调整读取范围');
      }
      final page = {
        'block_id': node.id,
        'type': node.type,
        'attributes': attrs,
        'delta': delta.slice(offset, end).toJson(),
        'text': text.substring(offset, end),
        'length': text.length,
        'next_offset': end < text.length ? end : null,
      };
      if (!forAskAi || jsonEncode(page).length <= _notePageBudget) {
        return _ok(page);
      }
      if (end == offset) return _error('oversized_block', '块属性过长');
      end = _textBoundary(text, (offset + end) ~/ 2);
    }
  }

  // Compose against original UTF-16 offsets, so early replacements never
  // shift later edits and untouched runs retain their links and formatting.
  Delta _editedDelta(Delta delta, List<Map<String, dynamic>> edits) {
    final text = delta.toPlainText();
    final ranges = <({int start, int end, Map<String, dynamic> edit})>[];
    for (final edit in edits) {
      final range = _object(edit, 'range');
      final start = range['start'], length = range['length'];
      if (start is! int ||
          length is! int ||
          start < 0 ||
          length < 0 ||
          start > text.length ||
          length > text.length - start ||
          _textBoundary(text, start) != start ||
          _textBoundary(text, start + length) != start + length) {
        throw const FormatException('文本范围越界或拆分了字符');
      }
      ranges.add((start: start, end: start + length, edit: edit));
    }
    ranges.sort((a, b) => a.start.compareTo(b.start));
    final change = Delta();
    var cursor = 0, last = -1;
    for (final r in ranges) {
      if (r.start < cursor || r.start == last) {
        throw const FormatException('同一块的编辑范围不能重叠');
      }
      change.retain(r.start - cursor);
      last = r.start;
      cursor = r.end;
      if (r.edit['action'] == 'format_text') {
        final attrs = _styles(_object(r.edit, 'attributes'));
        if (attrs.isEmpty || r.start == r.end) {
          throw const FormatException('格式属性或范围无效');
        }
        change.retain(r.end - r.start, attributes: attrs);
        continue;
      }
      final ops = r.edit['replacement_delta'];
      if (r.edit['action'] != 'edit_text' || ops is! List) {
        throw const FormatException('需要 edit_text 和 replacement_delta');
      }
      final inherited = r.start == r.end
          ? delta.sliceAttributes(r.start)
          : delta.slice(r.start, r.start + 1).firstOrNull?.attributes;
      for (final op in ops) {
        if (op is! Map ||
            op['insert'] is! String ||
            op.keys.any((k) => k != 'insert' && k != 'attributes')) {
          throw const FormatException('replacement_delta 只接受 insert 操作');
        }
        final attrs = op['attributes'];
        if (attrs != null && attrs is! Map) {
          throw const FormatException('attributes 必须是对象');
        }
        final merged = <String, dynamic>{
          if (inherited != null)
            for (final entry in inherited.entries)
              if (_inlineStyles.contains(entry.key) ||
                  _stringStyles.contains(entry.key))
                entry.key: entry.value,
          if (attrs is Map) ..._styles(attrs),
        }..removeWhere((_, value) => value == null);
        change.insert(
          op['insert'] as String,
          attributes: merged.isEmpty ? null : merged,
        );
      }
      change.delete(r.end - r.start);
    }
    return delta.compose(change);
  }

  Map<Node, Node> _batchPlan(Document document, Map<String, dynamic> args) {
    final edits = args['edits'];
    if (args.containsKey('block_id') ||
        edits is! List ||
        edits.isEmpty ||
        edits.length > 50) {
      throw const FormatException(
        'batch_edit 须提供 1 至 50 项修改，block_id 只能放在 edits 内',
      );
    }
    final groups = groupBy(
      edits.cast<Map<String, dynamic>>(),
      (e) => _requiredString(e, 'block_id'),
    );
    final plan = <Node, Node>{};
    void visit(Node parent) {
      for (final node in parent.children) {
        final group = groups.remove(node.id);
        if (group != null) {
          final delta = node.delta;
          if (delta == null) throw FormatException('目标不是文本块：${node.id}');
          final changes = <Map<String, dynamic>>[];
          Node? target;
          for (final edit in group) {
            if (edit['expected_text'] != delta.toPlainText()) {
              throw FormatException('块 ${node.id} 原文已变化，请重新读取');
            }
            if (edit['action'] == 'convert_block') {
              if (target != null) throw const FormatException('同一块只能转换一次');
              target = McpTools.createBlockNode(
                _requiredString(edit, 'target_type'),
                {},
              );
              if (target == null) throw const FormatException('无效目标类型');
            } else {
              if (isAgentChannel && !_allowed('document_text')) {
                throw const FormatException('局部编辑工具已关闭');
              }
              changes.add(edit);
            }
          }
          final attrs = node.attributes;
          if (target != null) {
            if (target.type != node.type) attrs.remove(HeadingBlockKeys.level);
            if (target.type != node.type ||
                target.type == HeadingBlockKeys.type) {
              attrs.addAll(target.attributes);
            }
          }
          attrs[blockComponentDelta] =
              (changes.isEmpty ? delta : _editedDelta(delta, changes)).toJson();
          plan[node] = Node(
            id: node.id,
            type: target?.type ?? node.type,
            attributes: attrs,
          );
        }
        if (groups.isEmpty) return;
        visit(node);
      }
    }

    visit(document.root);
    if (groups.isNotEmpty) throw FormatException('未找到文本块 ${groups.keys.first}');
    return plan;
  }

  Future<DocumentEditPreview> previewDocumentBatch(
    Map<String, dynamic> args,
  ) async {
    if (isAgentChannel && !_allowed('document_blocks')) {
      throw StateError('文档块工具已关闭');
    }
    _batchEdits.validate(args['edits']);
    final workspace = _requiredString(args, 'workspace_id'),
        page = _requiredString(args, 'page_id');
    final view = await _scopedView(workspace, page, write: true);
    final document = (await _readDocument(page, workspace))?.toDocument();
    if (document == null) throw StateError('无法读取文档');
    final plan = _batchPlan(document, args);
    final before = <String, dynamic>{}, after = <String, dynamic>{};
    final lines = ['${view.name} · ${plan.length} 个内容块'];
    String label(Node n) => switch (n.type) {
          HeadingBlockKeys.type => '标题 ${n.attributes[HeadingBlockKeys.level]}',
          ParagraphBlockKeys.type => '段落',
          _ => n.type,
        };
    for (final entry in plan.entries) {
      final node = entry.key, next = entry.value;
      before[node.id] = DocumentEditPreview._source(node);
      after[node.id] = next.toJson();
      final oldText = node.delta!.toPlainText(),
          newText = next.delta!.toPlainText();
      final title = label(node) == label(next)
          ? label(node)
          : '${label(node)} → ${label(next)}';
      lines.add(
        '$title · ${node.id}\n${oldText == newText ? oldText : '修改前：$oldText\n修改后：$newText'}',
      );
      for (final edit in (args['edits'] as List).cast<Map>()) {
        if (edit['block_id'] != node.id) continue;
        if (edit['action'] == 'format_text') {
          final range = edit['range'] as Map;
          final start = range['start'] as int;
          final selection =
              oldText.substring(start, start + (range['length'] as int));
          lines.add('「$selection」格式：${jsonEncode(edit['attributes'])}');
        } else if (edit['action'] == 'edit_text') {
          for (final op in edit['replacement_delta'] as List) {
            if (op['attributes'] != null) {
              lines.add('「${op['insert']}」格式：${jsonEncode(op['attributes'])}');
            }
          }
        }
      }
    }
    return DocumentEditPreview._(page, lines.join('\n\n'), before, after);
  }

  Future<CallToolResult> _editBatch(
    Map<String, dynamic> args, [
    DocumentEditPreview? approved,
  ]) async {
    final workspace = _requiredString(args, 'workspace_id'),
        page = _requiredString(args, 'page_id');
    final denied = await _requireWritableDocument(workspace, page);
    if (denied != null) return denied;
    final state = await _loadEditorState(page, workspace);
    if (state == null) return _error('document_unavailable', '无法读取文档');
    try {
      final plan = _batchPlan(state.document, args);
      if (approved != null && !approved._matches(page, plan)) {
        return _error('content_changed', '确认期间目标块或格式已改变，请重新读取后再修改。');
      }
      final tx = state.transaction;
      // A type change replaces the subtree. Keep its IDs so links, adjacent
      // insert anchors and edits targeting descendants still resolve.
      Node replacement(Node source) {
        final next = plan[source] ?? source;
        return Node(
          id: source.id,
          type: next.type,
          attributes: next.attributes,
          children: source.children.map(replacement).toList(),
        );
      }

      final replaced = <Node>{};
      for (final entry in plan.entries) {
        final node = entry.key, next = entry.value;
        var parent = node.parent;
        while (parent != null && !replaced.contains(parent)) {
          parent = parent.parent;
        }
        if (parent != null) continue;
        if (next.type == node.type) {
          tx.updateNode(node, next.attributes);
        } else {
          replaced.add(node);
          tx.deleteNode(node);
          tx.insertNode(node.path, replacement(node), deepCopy: false);
        }
      }
      final failure = await persistDocument(
        pageId: page,
        workspaceId: workspace,
        state: state,
        transaction: tx,
        batch: true,
        verify: (data) {
          const equality = DeepCollectionEquality();
          for (final next in plan.values) {
            final saved = data.blocks[next.id]?.toNode(meta: data.meta);
            if (saved == null ||
                !equality.equals(saved.toJson(), next.toJson())) {
              return false;
            }
          }
          // Replaced subtrees include unchanged children, not just edited rows.
          for (final root in replaced) {
            final expected = _findNode(state.document, root.id);
            final saved = data.buildNode(root.id);
            if (saved == null ||
                expected == null ||
                !equality.equals(_subtreeIds(saved), _subtreeIds(expected)) ||
                !equality.equals(saved.toJson(), expected.toJson())) {
              return false;
            }
          }
          return true;
        },
      );
      return failure ??
          _ok({
            'page_id': page,
            'block_ids': plan.keys.map((n) => n.id).toList(),
            'verified': true,
          });
    } finally {
      await _closeEditorState(page, state);
    }
  }
}

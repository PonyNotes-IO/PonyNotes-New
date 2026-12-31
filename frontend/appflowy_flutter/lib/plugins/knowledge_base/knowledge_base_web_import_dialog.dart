import 'dart:convert';
import 'dart:io';

import 'package:appflowy/plugins/knowledge_base/knowledge_base_service.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_settings.dart'
    show
        KnowledgeBaseChunkChoices,
        knowledgeBaseChunkLanguageLabels,
        knowledgeBaseChunkSeparatorLabels;
import 'package:appflowy/plugins/knowledge_base/knowledge_base_style.dart';
import 'package:appflowy/shared/af_icon_button.dart';
import 'package:appflowy/shared/settings/dropdown_overlay.dart';
import 'package:appflowy/shared/settings/rounded_dropdown.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:flowy_infra/file_picker/file_picker_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class KnowledgeBaseWebImportDialog extends _ImportConfirmation {
  const KnowledgeBaseWebImportDialog({
    super.key,
    required super.base,
    required super.service,
  }) : super(files: false);
}

class KnowledgeBaseFileImportDialog extends _ImportConfirmation {
  const KnowledgeBaseFileImportDialog({
    super.key,
    required super.base,
    required super.service,
    super.onFilesClosed,
  }) : super(files: true);
}

class _ImportConfirmation extends StatefulWidget {
  const _ImportConfirmation({
    super.key,
    required this.base,
    required this.service,
    required this.files,
    this.onFilesClosed,
  });
  final KnowledgeBase base;
  final KnowledgeBaseService service;
  final bool files;
  final void Function(Map<String, String> uploaded, bool complete)?
      onFilesClosed;

  @override
  State<_ImportConfirmation> createState() => _ImportConfirmationState();
}

enum _Section {
  tags('文档标签', 'Document tags', Icons.sell_outlined),
  parser('解析引擎', 'Parser engine', Icons.find_in_page_outlined),
  chunks('分块设置', 'Chunk settings', Icons.content_copy_outlined),
  images('图像处理', 'Image processing', Icons.image_outlined),
  audio('音频处理', 'Audio processing', Icons.volume_up_outlined),
  summary('文档摘要', 'Document summary', Icons.description_outlined),
  questions('AI 问题生成', 'AI question generation', Icons.chat_bubble_outline);

  const _Section(this.zh, this.en, this.icon);
  final String zh;
  final String en;
  final IconData icon;
  String label(BuildContext context) => kbText(context, zh, en);
}

class _ImportConfirmationState extends State<_ImportConfirmation> {
  static const _advancedChunkFields = {
    'separators',
    'token_limit',
    'languages'
  };
  static const _questionInstructionsLimit = 4000;
  final _form = GlobalKey<FormState>();
  final _url = TextEditingController();
  final _urlFocus = FocusNode();
  final _numbers = <String, TextEditingController>{
    for (final name in [
      'chunk_size',
      'chunk_overlap',
      'parent_chunk_size',
      'child_chunk_size',
      'token_limit',
      'question_count',
    ])
      name: TextEditingController(),
  };
  final _tags = <String>{};
  final _files = <PlatformFile>[];
  final _submitted = <PlatformFile, String>{};
  final _uploadErrors = <PlatformFile, String>{};
  final _engines = <String, String>{};
  final _duplicates = <PlatformFile>{};
  int _total = 0;
  int _completed = 0;
  PlatformFile? _current;
  final _uploaded = <String, String>{};
  int get _successes => _uploaded.length;
  bool _results = false;
  bool get _fileMode => widget.files;
  bool get _ready => _process.isNotEmpty;
  bool get _canUploadFiles =>
      _ready &&
      _pending.isNotEmpty &&
      _extensions.every(parserReady) &&
      (!needs('image') || modelReady('vlm_config')) &&
      (!needs('audio') || _audioReady);
  int get _maxFileBytes => _options['max_file_bytes'] as int;
  int get _maxFileMB => _maxFileBytes ~/ (1024 * 1024);
  List<PlatformFile> get _pending => [
        for (final file in _files)
          if (!_submitted.containsKey(file) && _fileProblem(file) == null) file,
      ];
  String extension(PlatformFile file) => file.extension?.toLowerCase() ?? '';
  Map<String, dynamic>? format(String ext) =>
      items('formats').where((f) => f['extension'] == ext).firstOrNull;
  Iterable<String> get _extensions => _pending.map(extension).toSet();
  bool needs(String kind) =>
      _fileMode && _extensions.any((ext) => format(ext)?['kind'] == kind);
  bool modelReady(String groupName) =>
      group(groupName)['enabled'] == true && group(groupName)['model_id'] != '';
  bool parserReady(String ext) => parsers(ext).any(
        (engine) => engine['id'] == (_engines[ext] ?? format(ext)?['engine']),
      );
  Map<String, dynamic> get _asr => group('asr_config');
  Iterable<Map<String, dynamic>> get _asrModels =>
      items('models').where((model) => model['type'] == 'ASR');
  Map<String, dynamic>? get _asrModel =>
      _asrModels.where((model) => model['id'] == _asr['model_id']).firstOrNull;
  bool get _needsAudio {
    if (_fileMode) return needs('audio');
    final name = Uri.tryParse(_confirmedUrl ?? '')?.pathSegments.lastOrNull;
    return name != null &&
        const {'mp3', 'wav', 'm4a', 'flac', 'ogg'}
            .any((ext) => name.toLowerCase().endsWith('.$ext'));
  }

  bool get _asrEnabled => _asr['enabled'] == true;
  String get _asrLanguage => (_asr['language'] as String? ?? '').trim();
  bool get _audioReady =>
      _asrEnabled &&
      _asrModel != null &&
      _pending.every((file) => audioModelProblem(file) == null);

  String? audioModelProblem(PlatformFile file) {
    if (format(extension(file))?['kind'] != 'audio' || !_asrEnabled) {
      return null;
    }
    final entry = _asrModel;
    final formats = entry?['audio_formats'] as List?;
    if (formats != null &&
        formats.isNotEmpty &&
        !formats.contains(extension(file))) {
      return text('所选语音识别模型不支持此格式。',
          'The selected speech model does not support this format.');
    }
    final limit = entry?['max_audio_bytes'] as int?;
    if (limit != null && limit > 0 && file.size > limit) {
      final mb = (limit / (1024 * 1024)).toStringAsFixed(1);
      return text('所选语音识别模型限制 $mb MB。',
          'The selected speech model allows up to $mb MB.');
    }
    return null;
  }

  Iterable<Map<String, dynamic>> parsers(String ext) => items('engines').where(
        (engine) => (engine['file_types'] as List).contains(ext),
      );
  Map<String, dynamic> _options = {};
  Map<String, dynamic> _process = {};
  bool get _summaryAvailable => _options['summary_available'] == true;
  bool get _summaryEnabled => _process['summary_enabled'] == true;
  _Section _section = _Section.tags;
  bool _showTagOptions = true;
  bool _showChunkOptions = false;
  final _chunkChoices = <String, List<String>>{};
  Map<String, dynamic>? get _imageOptions =>
      _options['image_options'] as Map<String, dynamic>?;
  final _imageParams = <String, dynamic>{};
  String? _imagePipeline;
  bool _imageVector = false;
  bool _showImageAdvanced = false;
  bool _showImageNotes = false;

  String _pipelineSlot(String id, String key) =>
      key.startsWith('$id.') ? key : '$id.$key';

  List<Map<String, dynamic>> get _imagePipelines =>
      (_imageOptions?['pipelines'] as List? ?? []).cast<Map<String, dynamic>>();

  Map<String, dynamic>? get _selectedPipeline =>
      _imagePipelines.where((p) => p['id'] == _imagePipeline).firstOrNull;

  List<Map<String, dynamic>> get _pipelineFields =>
      (_selectedPipeline?['fields'] as List? ?? [])
          .cast<Map<String, dynamic>>();

  String? _confirmedUrl;
  String? _error;
  bool _busy = false;
  Map<String, dynamic> get _chunk => group('chunking_config');
  bool get _hasChunkOptions => _advancedChunkFields.every(_chunk.containsKey);
  bool get _structuredChunking => _chunk['strategy'] != 'legacy';
  Map<String, dynamic> get _uploadProcess {
    final tokenLimit = int.tryParse(_numbers['token_limit']!.text);
    final pipeline = _selectedPipeline;
    final useImages = group('vlm_config')['enabled'] == true;
    final selectedParams = {
      if (pipeline != null)
        for (final field in _pipelineFields)
          if (['bool', 'enum', 'string'].contains(field['type']))
            _pipelineSlot(_imagePipeline!, field['key'] as String):
                _imageParams[_pipelineSlot(
                        _imagePipeline!, field['key'] as String)] ??
                    field['default'],
    };
    return {
      ..._process,
      'asr_config': {
        ..._asr,
        'model_id': _asrModel?['id'] ?? '',
        'language': _asrEnabled ? _asrLanguage : '',
      },
      if (_imageOptions != null)
        'image_vector_enabled': useImages &&
            _imageOptions?['vector_available'] == true &&
            _imageVector,
      if (useImages && pipeline != null) ...{
        'image_pipeline': _imagePipeline,
        'image_pipeline_params': selectedParams,
      },
      'chunking_config': {
        for (final entry in _chunk.entries)
          if (!_advancedChunkFields.contains(entry.key)) entry.key: entry.value,
        if (_hasChunkOptions &&
            _structuredChunking &&
            tokenLimit != null &&
            tokenLimit != _chunk['token_limit'])
          'token_limit': tokenLimit,
        if (_hasChunkOptions)
          for (final entry in _chunkChoices.entries)
            if (entry.key != 'languages' || _structuredChunking)
              entry.key: entry.value,
      },
    };
  }

  Map<String, dynamic> group(String name) =>
      _process[name] as Map<String, dynamic>;
  List<Map<String, dynamic>> items(String name) =>
      (_options[name] as List).cast<Map<String, dynamic>>();
  String text(String zh, String en) => kbText(context, zh, en);
  bool numberEnabled(String name) => switch (name) {
        'parent_chunk_size' ||
        'child_chunk_size' =>
          _chunk['enable_parent_child'] == true,
        'question_count' =>
          group('question_generation_config')['enabled'] == true,
        'token_limit' => _hasChunkOptions &&
            _structuredChunking &&
            _numbers['token_limit']!.text != '${_chunk['token_limit']}',
        _ => true,
      };

  @override
  void initState() {
    super.initState();
    if (_fileMode) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _pickFiles();
      });
    }
  }

  String? _fileProblem(PlatformFile file) {
    if (file.size == 0) {
      return text(
        '空文件（0 字节）',
        'Empty file (0 bytes)',
      );
    }
    if (file.size > _maxFileBytes) {
      return text('文件超过 $_maxFileMB MB。', 'The file exceeds $_maxFileMB MB.');
    }
    if (format(extension(file)) == null) {
      return text('不支持此文件格式（不支持视频）。',
          'Unsupported file format. Video is not supported.');
    }
    return null;
  }

  void _loadOptions(Map<String, dynamic> options) {
    _options = options;
    _process = options['process_config'] as Map<String, dynamic>;
    for (final entry in _numbers.entries) {
      final defaults = entry.key == 'question_count'
          ? group('question_generation_config')
          : _chunk;
      entry.value.text = defaults[entry.key]?.toString() ?? '';
    }
    _tags.clear();
    _section = _Section.tags;
    _showTagOptions = true;
    _showChunkOptions = false;
    _chunkChoices.clear();
    _imagePipeline = _imageOptions?['pipeline'] as String?;
    _imageParams
      ..clear()
      ..addAll(
          (_imageOptions?['params'] as Map?)?.cast<String, dynamic>() ?? {});
    _imageVector = _imageOptions?['vector_enabled'] == true;
    _showImageAdvanced = false;
    _showImageNotes = false;
  }

  Future<void> _pickFiles() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (!_ready) {
        final options = await widget.service
            .post('file_import_options', widget.base.target);
        if (!mounted) return;
        setState(() => _loadOptions(options));
      }
      final picked = await getIt<FilePickerService>().pickFiles(
        type: FileType.custom,
        allowedExtensions:
            items('formats').map((f) => f['extension'] as String).toList(),
        allowMultiple: true,
        allowCompression: false,
        withData: kIsWeb,
      );
      if (!mounted || picked == null) return;
      setState(() {
        for (final file in picked.files) {
          if (!kIsWeb &&
              file.path != null &&
              _files.any((existing) => existing.path == file.path)) {
            continue;
          }
          _files.add(file);
        }
        if (_extensions.any((ext) => !parserReady(ext))) {
          _section = _Section.parser;
        } else if (needs('image') && !modelReady('vlm_config')) {
          _section = _Section.images;
        } else if (needs('audio') && !_audioReady) {
          _section = _Section.audio;
        }
      });
    } catch (error) {
      if (mounted)
        setState(() => _error = error is KnowledgeBaseException
            ? kbError(context, error)
            : text('无法读取所选文件。', 'Unable to read the selected files.'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _uploadFiles() async {
    final batch = _pending;
    _total = batch.length;
    _completed = 0;
    for (final file in batch) {
      if (!mounted) return;
      setState(() => _current = file);
      try {
        final path = kIsWeb ? null : file.path;
        final source = path == null ? null : File(path);
        final ext = extension(file);
        final id = await widget.service.uploadFile(
          widget.base,
          name: file.name,
          size: source == null ? file.bytes!.length : await source.length(),
          contents: source?.openRead() ?? Stream.value(file.bytes!),
          options: {
            'tag_ids': _tags.toList(),
            'process_config': {
              ..._uploadProcess,
              'parser_engine_rules': [
                if (_engines[ext] case final engine?)
                  {
                    'file_types': [ext],
                    'engine': engine
                  },
              ],
            },
          },
        );
        if (!mounted) return;
        _uploaded[id] = file.name;
        setState(() {
          _submitted[file] = text('已提交解析', 'Submitted for indexing');
        });
      } catch (error) {
        if (!mounted) return;
        setState(() {
          if (error is KnowledgeBaseException && error.status == 409) {
            _duplicates.add(file);
            _submitted[file] = kbError(context, error);
          } else {
            _uploadErrors[file] = error is FileSystemException
                ? text('无法读取此文件。', 'Unable to read this file.')
                : kbError(context, error);
          }
        });
      } finally {
        _completed++;
        _current = null;
      }
    }
    if (!mounted) return;
    if (_successes == _files.length) {
      _close();
    } else {
      setState(() => _results = true);
    }
  }

  void _close() {
    if (_fileMode)
      widget.onFilesClosed?.call(_uploaded, _successes == _files.length);
    Navigator.of(context).pop(_fileMode ? _successes > 0 : null);
  }

  @override
  void dispose() {
    _url.dispose();
    _urlFocus.dispose();
    for (final controller in _numbers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _confirm() async {
    if (_busy || !_form.currentState!.validate()) return;
    if ((_fileMode || _confirmedUrl != null) && !_validateSettings()) return;
    setState(() {
      _busy = true;
      _error = null;
      _uploadErrors.clear();
    });
    try {
      if (!_fileMode && _confirmedUrl == null) {
        final options =
            await widget.service.post('web_import_options', widget.base.target);
        if (!mounted) return;
        if (options['version'] != 2) {
          throw const KnowledgeBaseException(404, action: 'web_import_options');
        }
        setState(() {
          _loadOptions(options);
          _confirmedUrl = _url.text.trim();
          if (_needsAudio && !_audioReady) _section = _Section.audio;
        });
      } else {
        for (final entry in _numbers.entries) {
          if (entry.key == 'token_limit' || !numberEnabled(entry.key)) continue;
          final target = entry.key == 'question_count'
              ? group('question_generation_config')
              : _chunk;
          target[entry.key] = int.parse(entry.value.text);
        }
        if (_fileMode) {
          await _uploadFiles();
          return;
        }
        await widget.service.post('import_url', {
          ...widget.base.target,
          'url': _confirmedUrl,
          'tag_ids': _tags.toList(),
          'process_config': _uploadProcess,
        });
        if (mounted) Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (mounted) setState(() => _error = kbError(context, error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool _validateSettings() {
    for (final (name, min, max) in [
      ('chunk_size', 100, 4000),
      ('chunk_overlap', 0, 500),
      ('parent_chunk_size', 100, 20000),
      ('child_chunk_size', 100, 4000),
      ('token_limit', 0, 100000),
      ('question_count', 1, 10),
    ]) {
      if (!numberEnabled(name)) continue;
      final value = int.tryParse(_numbers[name]!.text);
      if (value == null || value < min || value > max) {
        setState(() {
          _section =
              name == 'question_count' ? _Section.questions : _Section.chunks;
          if (name == 'token_limit') _showChunkOptions = true;
          _error = text(
            '请检查${_section.label(context)}：请输入 $min–$max 的整数。',
            'Check ${_section.label(context)}: enter an integer from $min to $max.',
          );
        });
        return false;
      }
    }
    if (int.parse(_numbers['chunk_overlap']!.text) >=
            int.parse(_numbers['chunk_size']!.text) ||
        (_chunk['enable_parent_child'] == true &&
            int.parse(_numbers['child_chunk_size']!.text) >
                int.parse(_numbers['parent_chunk_size']!.text))) {
      setState(() {
        _section = _Section.chunks;
        _error = text(
          '重叠必须小于分块大小，子块不能大于父块。',
          'Overlap must be smaller than the chunk; children cannot exceed the parent.',
        );
      });
      return false;
    }
    final tableInstructions = _chunk['table_metadata_instructions'] as String?;
    if (tableInstructions != null &&
        utf8.encode(tableInstructions).length > 4000) {
      setState(() {
        _section = _Section.images;
        _error = text('表格元数据生成要求最多 4000 字节。',
            'Table metadata instructions may use up to 4000 bytes.');
      });
      return false;
    }
    if (group('vlm_config')['enabled'] == true &&
        _imagePipeline == 'default' &&
        _imageParams['default.caption_enabled'] == false &&
        _imageParams['default.ocr_enabled'] == false) {
      setState(() {
        _section = _Section.images;
        _error = text(
            '请至少开启图片描述或文字识别。', 'Enable image caption or text recognition.');
      });
      return false;
    }
    for (final name in ['vlm_config', 'asr_config']) {
      if (group(name)['enabled'] == true &&
          (name == 'asr_config' ? _asrModel == null : !modelReady(name))) {
        setState(() {
          _section = name == 'vlm_config' ? _Section.images : _Section.audio;
          _error = text(
            '请选择${_section.label(context)}模型。',
            'Select a model for ${_section.label(context)}.',
          );
        });
        return false;
      }
    }
    if (_asrEnabled &&
        (utf8.encode(_asrLanguage).length > 32 ||
            _asrLanguage.contains('\u0000'))) {
      setState(() {
        _section = _Section.audio;
        _error = text(
          '请使用简短的语言代码，例如 zh 或 en。',
          'Enter a short language code, for example zh or en.',
        );
      });
      return false;
    }
    return true;
  }

  InputDecoration decoration(String label) => InputDecoration(
        labelText: label,
        isDense: true,
        border: const OutlineInputBorder(),
      );
  Widget instructions(
    String name,
    String field,
    String zh,
    String en, {
    int maxLength = 1000,
    String fallback = '',
    String? helperText,
  }) =>
      Padding(
        padding: const EdgeInsets.only(top: 16),
        child: TextFormField(
          key: ValueKey('$name-$field'),
          initialValue: group(name)[field] as String? ?? fallback,
          enabled: !_busy,
          maxLength: maxLength,
          minLines: 1,
          maxLines: 3,
          decoration: decoration(text(zh, en)).copyWith(
            helperText: helperText,
            helperMaxLines: 3,
          ),
          onChanged: (value) => group(name)[field] = value.trim(),
        ),
      );
  Widget toggle(
    String zh,
    String en,
    bool value,
    ValueChanged<bool>? changed,
  ) =>
      SwitchListTile.adaptive(
        contentPadding: EdgeInsets.zero,
        title: Text(text(zh, en)),
        value: value,
        onChanged: _busy ? null : changed,
      );
  Widget model(String name, String kind, {String? label}) {
    final models = items('models').where((m) => m['type'] == kind).toList();
    if (models.isEmpty) {
      return Text(
        text(
          '当前没有可用模型。请在模型配置中添加对应类型的模型，再重新打开此窗口。',
          'No model is available. Add the appropriate model in Model Settings, then reopen this dialog.',
        ),
      );
    }
    return roundedDropdownFormField<String>(
      context: context,
      key: ValueKey('$name-model'),
      isExpanded: true,
      initialValue: group(name)['model_id'] == ''
          ? null
          : group(name)['model_id'] as String,
      decoration: dropdownDecoration(
        context,
        label ?? text('模型', 'Model'),
        outlined: true,
      ),
      items: [
        for (final m in models)
          DropdownMenuItem(
            value: m['id'] as String,
            child: Text(m['name'] as String, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: _busy
          ? null
          : (value) => setState(() => group(name)['model_id'] = value),
    );
  }

  String status(_Section section) => switch (section) {
        _Section.tags => _tags.isEmpty
            ? text('未设置', 'None')
            : text('${_tags.length} 个标签', '${_tags.length} selected'),
        _Section.parser when _fileMode =>
          _extensions.any((ext) => !parserReady(ext))
              ? text('待配置', 'Needs attention')
              : _extensions.any(_engines.containsKey)
                  ? text('自定义', 'Custom')
                  : text('知识库默认', 'Library default'),
        _Section.parser => _webParserRule['engine'] == ''
            ? text('默认', 'Default')
            : _webParserRule['engine'] as String,
        _Section.chunks =>
          '${text('分块', 'Chunk')} ${_numbers['chunk_size']!.text} · ${_chunk['enable_parent_child'] == true ? text('父子分块', 'Parent-child') : text('普通分块', 'Standard')}',
        _Section.images
            when (needs('image') || group('vlm_config')['enabled'] == true) &&
                !modelReady('vlm_config') =>
          text('待配置', 'Needs attention'),
        _Section.audio when (_needsAudio || _asrEnabled) && !_audioReady =>
          text('待配置', 'Needs attention'),
        _Section.images => group('vlm_config')['enabled'] == true
            ? text('已开启', 'On')
            : text('未开启', 'Off'),
        _Section.audio =>
          _asrEnabled ? _asrModel!['name'] as String : text('未开启', 'Off'),
        _Section.summary => !_summaryAvailable
            ? text('待配置', 'Needs attention')
            : _summaryEnabled
                ? text('已开启', 'On')
                : text('未开启', 'Off'),
        _Section.questions =>
          group('question_generation_config')['enabled'] == true
              ? text(
                  '${_numbers['question_count']!.text} 个',
                  '${_numbers['question_count']!.text} questions',
                )
              : text('未开启', 'Off'),
      };

  List<Widget> _tagFields(KnowledgeBaseStyle style) {
    final tags = items('tags');
    final enabled = !_busy && tags.isNotEmpty;
    final selected = tags.where((tag) => _tags.contains(tag['id']));
    final radius = BorderRadius.circular(12);
    return [
      Text(
        text('为本批次导入的所有文档选择标签，可多选',
            'Choose tags for all documents in this batch.'),
        style: style.label.copyWith(color: style.secondary, fontSize: 15),
      ),
      const SizedBox(height: 39),
      Text(
        text('请选择标签（可多选）', 'Select tags (optional)'),
        style: style.label.copyWith(
          fontSize: 15,
          color: style.primary,
          fontWeight: FontWeight.w600,
        ),
      ),
      const SizedBox(height: 8),
      Material(
        color: style.fill,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: style.border.withValues(alpha: 0.45)),
        ),
        child: InkWell(
          borderRadius: radius,
          onTap: enabled
              ? () => setState(() => _showTagOptions = !_showTagOptions)
              : null,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 46),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                children: [
                  Expanded(
                    child: selected.isEmpty
                        ? Text(
                            tags.isEmpty
                                ? text('此知识库暂无标签。',
                                    'This knowledge base has no tags.')
                                : text('选择标签', 'Select tags'),
                            style: style.label,
                          )
                        : Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              for (final tag in selected)
                                InputChip(
                                  label: Text(
                                    tag['name'] as String,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  labelStyle: style.label
                                      .copyWith(color: style.primary),
                                  labelPadding: const EdgeInsets.only(left: 4),
                                  padding:
                                      const EdgeInsets.symmetric(horizontal: 4),
                                  visualDensity: VisualDensity.compact,
                                  materialTapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  backgroundColor: style.surface,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(5),
                                    side: BorderSide(color: style.border),
                                  ),
                                  deleteIcon: const Icon(Icons.close, size: 13),
                                  deleteIconColor: style.muted,
                                  deleteButtonTooltipMessage:
                                      text('移除标签', 'Remove tag'),
                                  onDeleted: enabled
                                      ? () => setState(
                                          () => _tags.remove(tag['id']))
                                      : null,
                                ),
                            ],
                          ),
                  ),
                  const SizedBox(width: 8),
                  Icon(Icons.expand_more, size: 18, color: style.muted),
                ],
              ),
            ),
          ),
        ),
      ),
      if (_showTagOptions && tags.isNotEmpty) ...[
        const SizedBox(height: 6),
        DecoratedBox(
          decoration: BoxDecoration(
            color: style.surface,
            borderRadius: BorderRadius.circular(15),
            border: Border.all(color: style.border.withValues(alpha: 0.6)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.05),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 218),
            child: ListView.separated(
              padding: const EdgeInsets.all(6),
              primary: false,
              shrinkWrap: true,
              itemCount: tags.length,
              separatorBuilder: (_, __) => const SizedBox(height: 3),
              itemBuilder: (context, index) {
                final tag = tags[index];
                final id = tag['id'] as String;
                final checked = _tags.contains(id);
                return Material(
                  color: checked ? style.fill : style.surface,
                  borderRadius: BorderRadius.circular(8),
                  child: Theme(
                    data: Theme.of(context).copyWith(
                      listTileTheme: const ListTileThemeData(
                        minLeadingWidth: 24,
                        horizontalTitleGap: 4,
                      ),
                      checkboxTheme: CheckboxThemeData(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(5),
                        ),
                        side: BorderSide(color: style.border, width: 1.5),
                      ),
                    ),
                    child: CheckboxListTile(
                      value: checked,
                      activeColor: KnowledgeBaseStyle.orange,
                      checkColor: Colors.white,
                      controlAffinity: ListTileControlAffinity.leading,
                      dense: true,
                      visualDensity:
                          const VisualDensity(horizontal: -4, vertical: -3),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 1),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                      title: Text(
                        tag['name'] as String,
                        style: style.label.copyWith(color: style.primary),
                      ),
                      onChanged: enabled
                          ? (checked) => setState(() {
                                if (checked == true) {
                                  _tags.add(id);
                                } else {
                                  _tags.remove(id);
                                }
                              })
                          : null,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    ];
  }

  Map<String, dynamic> get _webParserRule =>
      (_process['parser_engine_rules'] as List).first as Map<String, dynamic>;

  String _fileFormatLabel(String ext) => switch (ext) {
        'pdf' => text('PDF 文档', 'PDF document'),
        'doc' || 'docx' => text('Word 文档', 'Word document'),
        'ppt' || 'pptx' => text('演示文档', 'Presentation'),
        'xls' || 'xlsx' => text('Excel 表格', 'Excel spreadsheet'),
        'epub' => text('电子书', 'E-book'),
        'htm' || 'html' => text('网页归档', 'Web archive'),
        'csv' => text('CSV 文件', 'CSV file'),
        'md' || 'markdown' => 'Markdown',
        'txt' => text('纯文本', 'Plain text'),
        'json' => text('JSON 文件', 'JSON file'),
        _ => switch (format(ext)?['kind']) {
            'image' => text('图片', 'Image'),
            'audio' => text('音频', 'Audio'),
            _ => ext.toUpperCase(),
          },
      };

  String _parserLabel(Map<String, dynamic> engine) => switch (engine['id']) {
        'builtin' => text('内置', 'Built-in'),
        'markitdown' => 'MarkItDown',
        'opendataloader' => 'OpenDataLoader',
        _ => engine['name'] as String,
      };

  List<Widget> _parserFields(KnowledgeBaseStyle style) {
    final builtInDefault = text('内置（默认）', 'Built-in (default)');
    if (!_fileMode) {
      return [
        _parserRow(
          style,
          extension: 'html',
          title: text('网页链接', 'Web link'),
          selected: _webParserRule['engine'] as String,
          choices: {
            '': builtInDefault,
            for (final engine in items('engines'))
              engine['id'] as String: _parserLabel(engine),
          },
          onChanged: (value) => _webParserRule['engine'] = value,
        ),
      ];
    }

    return [
      if (_extensions.isEmpty)
        Text(text('暂无待解析的文件。', 'No files to parse.'), style: style.label),
      for (final ext in _extensions) _fileParserRow(style, ext, builtInDefault),
    ];
  }

  Widget _fileParserRow(
    KnowledgeBaseStyle style,
    String ext,
    String builtInDefault,
  ) {
    final engines = {
      for (final engine in parsers(ext))
        engine['id'] as String: _parserLabel(engine),
    };
    final defaultEngine = format(ext)!['engine'] as String;
    final defaultName = engines[defaultEngine] ?? defaultEngine;
    final selected = _engines[ext] ?? '';
    return _parserRow(
      style,
      extension: ext,
      title: _fileFormatLabel(ext),
      selected: selected,
      choices: {
        '': defaultEngine == 'builtin'
            ? builtInDefault
            : text('$defaultName（默认）', '$defaultName (default)'),
        for (final entry in engines.entries)
          if (entry.key != defaultEngine || entry.key == selected)
            entry.key: entry.value,
      },
      error: parserReady(ext)
          ? null
          : engines.isEmpty
              ? text(
                  '此格式暂无可用解析引擎，请联系管理员。',
                  'No parser is available for this format. Contact your administrator.',
                )
              : text(
                  '默认引擎不可用，请选择其他引擎。',
                  'The default parser is unavailable. Choose another.',
                ),
      onChanged: (value) {
        if (value.isEmpty) {
          _engines.remove(ext);
        } else {
          _engines[ext] = value;
        }
      },
    );
  }

  Widget _parserRow(
    KnowledgeBaseStyle style, {
    required String extension,
    required String title,
    required String selected,
    required Map<String, String> choices,
    required ValueChanged<String> onChanged,
    String? error,
  }) {
    final selectable = choices.length > 1;
    final radius = BorderRadius.circular(11);
    final label = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(title, style: style.label.copyWith(color: style.primary)),
        const SizedBox(height: 4),
        DecoratedBox(
          decoration: BoxDecoration(
            color: style.fill,
            borderRadius: BorderRadius.circular(5),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            child: Text(
              '.$extension',
              style: style.caption.copyWith(color: style.secondary),
            ),
          ),
        ),
      ],
    );
    final picker = Semantics(
      label: '$title .$extension',
      child: roundedDropdownFormField<String>(
        context: context,
        key: ValueKey('parser-$extension'),
        initialValue: selected,
        isExpanded: true,
        icon: selectable
            ? const Icon(Icons.expand_more, size: 18)
            : const SizedBox.shrink(),
        iconEnabledColor: style.secondary,
        dropdownColor: style.surface,
        borderRadius: radius,
        style: Theme.of(context)
            .textTheme
            .bodyMedium
            ?.merge(style.label)
            .copyWith(color: style.primary),
        decoration: InputDecoration(
          filled: true,
          fillColor: style.controlFill,
          isDense: true,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          border: OutlineInputBorder(
            borderRadius: radius,
            borderSide: BorderSide.none,
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: radius,
            borderSide: BorderSide(color: style.secondary),
          ),
          errorText: error,
          errorMaxLines: 4,
        ),
        items: [
          for (final entry in choices.entries)
            DropdownMenuItem(
              value: entry.key,
              child: Text(
                entry.value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: !selectable || _busy
            ? null
            : (value) {
                if (value != null) setState(() => onChanged(value));
              },
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: style.border, width: .5)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: LayoutBuilder(
          builder: (context, constraints) => constraints.maxWidth < 360
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [label, const SizedBox(height: 8), picker],
                )
              : Row(
                  children: [
                    Expanded(flex: 3, child: label),
                    const SizedBox(width: 16),
                    Expanded(flex: 5, child: picker),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _settingRow(
    KnowledgeBaseStyle style, {
    required String title,
    required String help,
    required Widget control,
    double controlWidth = 256,
    bool isRequired = false,
  }) {
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: style.border, width: 0.5)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 23),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final label = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(
                  TextSpan(
                    text: title,
                    children: [
                      if (isRequired)
                        TextSpan(
                            text: ' *', style: TextStyle(color: style.accent)),
                    ],
                  ),
                  style: style.label.copyWith(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: style.primary,
                  ),
                ),
                const SizedBox(height: 6),
                Text(help,
                    style: style.caption.copyWith(color: style.secondary)),
              ],
            );
            if (constraints.maxWidth < 360) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  label,
                  const SizedBox(height: 10),
                  SizedBox(width: controlWidth, child: control),
                ],
              );
            }
            return Row(
              children: [
                Expanded(child: label),
                const SizedBox(width: 24),
                SizedBox(
                  width: controlWidth.clamp(0.0, constraints.maxWidth * 0.46),
                  child: control,
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  InputDecoration _settingFieldDecoration(KnowledgeBaseStyle style) {
    final radius = BorderRadius.circular(11);
    return InputDecoration(
      filled: true,
      fillColor: style.controlFill,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: style.secondary),
      ),
    );
  }

  List<Widget> _chunkFields(KnowledgeBaseStyle style) {
    final strategyTitle = text('分块策略', 'Chunking strategy');
    final parentTitle = text('父子分块', 'Parent-child chunks');
    final parentChild = _chunk['enable_parent_child'] == true;
    final radius = BorderRadius.circular(11);
    final fieldStyle = Theme.of(context).textTheme.bodyMedium!.merge(
          style.label.copyWith(
            color: style.primary,
            fontWeight: FontWeight.w500,
          ),
        );
    final fieldDecoration = _settingFieldDecoration(style);
    Widget size(String field, String title, String help,
        {bool enabled = true}) {
      return _settingRow(
        style,
        title: title,
        help: help,
        controlWidth: 146,
        control: Semantics(
          label: title,
          child: TextFormField(
            key: ValueKey(field),
            controller: _numbers[field],
            enabled: !_busy && enabled,
            textAlign: TextAlign.center,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            style: fieldStyle,
            decoration: fieldDecoration,
            onChanged: field == 'chunk_size' ? (_) => setState(() {}) : null,
          ),
        ),
      );
    }

    Widget choices(
      String field,
      String title,
      String help,
      String placeholder,
      Map<String, String> options,
    ) {
      final separators = field == 'separators';
      final initial = (_chunk[field] as List).cast<String>();
      return _settingRow(
        style,
        title: title,
        help: help,
        control: KnowledgeBaseChunkChoices(
          key: ValueKey(field),
          title: title,
          placeholder: placeholder,
          options: options,
          selected: _chunkChoices[field] ?? initial,
          enabled: !_busy && (separators || _structuredChunking),
          allowCustom: separators,
          maxSelections: 20,
          maxCustomLength: 64,
          onChanged: (items) => setState(() {
            if (listEquals(initial, items)) {
              _chunkChoices.remove(field);
            } else {
              _chunkChoices[field] = items;
            }
          }),
        ),
      );
    }

    return [
      Text(
        text(
          '设置文档在嵌入前的切分方式。默认值适用于大多数场景。',
          'Choose how documents are split before embedding. The defaults work for most imports.',
        ),
        style: style.label.copyWith(color: style.secondary),
      ),
      const SizedBox(height: 12),
      _settingRow(
        style,
        title: strategyTitle,
        help: text(
          '自动模式会分析文档结构并选择切分策略。',
          'Automatic mode analyzes the document structure and selects a strategy.',
        ),
        control: Semantics(
          label: strategyTitle,
          child: roundedDropdownFormField<String>(
            context: context,
            initialValue: _chunk['strategy'] as String,
            isExpanded: true,
            icon: const Icon(Icons.expand_more, size: 18),
            iconEnabledColor: style.secondary,
            dropdownColor: style.surface,
            borderRadius: radius,
            style: fieldStyle,
            decoration: fieldDecoration,
            items: [
              for (final (value, zh, en) in const [
                ('auto', '自动拆分（推荐）', 'Automatic (recommended)'),
                ('heading', '按标题拆分', 'By heading'),
                ('heuristic', '智能段落拆分', 'By paragraph'),
                ('recursive', '递归拆分', 'Recursive'),
                ('legacy', '传统拆分', 'Legacy'),
              ])
                DropdownMenuItem(
                  value: value,
                  child: Text(text(zh, en), overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: _busy
                ? null
                : (value) => setState(() => _chunk['strategy'] = value),
          ),
        ),
      ),
      size(
        'chunk_size',
        text('分块大小', 'Chunk size'),
        text(
          '每个分块的最大字符数（100–4000）。常见问答可用 200–400，长篇叙述可用 1000–2000。',
          'Maximum characters per chunk (100–4000). Try 200–400 for FAQs or 1000–2000 for long narratives.',
        ),
      ),
      size(
        'chunk_overlap',
        text('分块重叠', 'Chunk overlap'),
        text(
          '相邻分块共享的字符数（0–500）。增加重叠可以保留切分处的上下文。',
          'Characters shared by adjacent chunks (0–500). An overlap preserves context at the break.',
        ),
      ),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: Semantics(
          expanded: _showChunkOptions,
          child: TextButton.icon(
            onPressed: _busy
                ? null
                : () =>
                    setState(() => _showChunkOptions = !_showChunkOptions),
            style: TextButton.styleFrom(
              foregroundColor: style.accent,
              padding: const EdgeInsets.symmetric(horizontal: 4),
            ),
            icon: Icon(
              _showChunkOptions ? Icons.expand_less : Icons.expand_more,
              size: 18,
            ),
            label: Text(text('更多处理选项', 'More processing options')),
          ),
        ),
      ),
      if (_showChunkOptions)
        if (!_hasChunkOptions)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              text(
                '当前服务暂不支持在上传时修改分隔符、Token 上限和语言提示。本次导入将使用知识库设置。',
                'This server uses the library settings for separators, token limits, and language hints.',
              ),
              style: style.caption.copyWith(color: style.secondary),
            ),
          )
        else ...[
          choices(
            'separators',
            text('分隔符', 'Separators'),
            text(
              '按所选顺序尝试分隔符。留空使用解析引擎的默认值。',
              'Try separators in the selected order. Leave empty to use engine defaults.',
            ),
            text('引擎默认', 'Engine defaults'),
            knowledgeBaseChunkSeparatorLabels(context),
          ),
          size(
            'token_limit',
            text('每块 Token 上限', 'Token limit per chunk'),
            text(
              '设为 0 时仅按字符数切分。',
              'Set to 0 to apply the character limit alone.',
            ),
            enabled: _structuredChunking,
          ),
          choices(
            'languages',
            text('语言提示', 'Language hints'),
            text(
              '提示解析引擎识别文档结构。留空时自动检测语言。',
              'Help the engine detect document structure. Leave empty to detect the language automatically.',
            ),
            text('自动检测', 'Auto-detect'),
            knowledgeBaseChunkLanguageLabels(context),
          ),
        ],
      _settingRow(
        style,
        title: parentTitle,
        help: text(
          '检索时匹配较小的子块，再返回所属父块作为上下文，适合长文档。',
          'Match smaller child chunks and return their parent as context. Useful for long documents.',
        ),
        controlWidth: 56,
        control: Semantics(
          label: parentTitle,
          child: Switch(
            key: const ValueKey('enable_parent_child'),
            value: parentChild,
            activeTrackColor: style.accent,
            activeThumbColor: Colors.white,
            inactiveTrackColor: style.border,
            inactiveThumbColor: style.surface,
            trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
            onChanged: _busy
                ? null
                : (value) =>
                    setState(() => _chunk['enable_parent_child'] = value),
          ),
        ),
      ),
      if (parentChild) ...[
        size(
          'parent_chunk_size',
          text('父块大小', 'Parent chunk size'),
          text('返回给模型的上下文字符数。', 'Characters returned to the model as context.'),
        ),
        size(
          'child_chunk_size',
          text('子块大小', 'Child chunk size'),
          text('用于向量匹配的字符数。', 'Characters used for vector matching.'),
        ),
      ],
    ];
  }

  List<Widget> _audioFields(KnowledgeBaseStyle style) {
    final enabledLabel = text('启用音频语音识别', 'Enable audio transcription');
    final modelLabel = text('ASR 模型', 'ASR model');
    final languageLabel = text('音频语言提示', 'Audio language hint');
    final models = _asrModels.toList();
    final field = _settingFieldDecoration(style).copyWith(
      hintStyle: style.label.copyWith(color: style.muted),
    );
    final warning = switch (models) {
      [] => text(
          '暂无可用 ASR 模型。请在模型配置中添加后重新打开此窗口。',
          'Add an ASR model in Model Settings and reopen this dialog.',
        ),
      _ when _audioReady => null,
      _ when _asrEnabled && _asrModel != null => text(
          '部分音频不符合所选模型的格式或大小限制。请更换模型或移除对应文件。',
          'Some audio files do not meet this model’s format or size limits. Change the model or remove those files.',
        ),
      _ when _needsAudio => text(
          '含音频内容，请启用语音识别并选择模型。',
          'This batch contains audio. Enable transcription and select an ASR model.',
        ),
      _ when _asrEnabled => text('请选择 ASR 模型。', 'Select an ASR model.'),
      _ => null,
    };
    return [
      Text(
        text(
          '配置语音识别（ASR），将上传的音频转写成可检索的文本。常见格式包括 mp3、wav、m4a、flac、ogg。暂不支持视频上传。',
          'Use speech recognition (ASR) to transcribe uploaded audio into searchable text. Common formats include MP3, WAV, M4A, FLAC and OGG. Video uploads are unsupported.',
        ),
        style: style.label.copyWith(color: style.secondary, height: 1.5),
      ),
      if (warning != null)
        Padding(
          padding: const EdgeInsets.only(top: 22),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: style.fill,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Semantics(
                liveRegion: true,
                child: Row(
                  children: [
                    Icon(Icons.error, size: 17, color: style.accent),
                    const SizedBox(width: 9),
                    Expanded(child: Text(warning, style: style.caption)),
                  ],
                ),
              ),
            ),
          ),
        ),
      _settingRow(
        style,
        title: enabledLabel,
        help: text(
          '上传音频后，系统自动将语音转写为文本，用于解析和检索。',
          'Transcribe audio automatically for parsing and search.',
        ),
        controlWidth: 58,
        control: Semantics(
          label: enabledLabel,
          child: Switch(
            key: const ValueKey('asr-enabled'),
            value: _asrEnabled,
            activeTrackColor: style.accent,
            onChanged: _busy || (models.isEmpty && !_asrEnabled)
                ? null
                : (value) => setState(() {
                      _asr['enabled'] = value;
                      if (_fileMode &&
                          value &&
                          _asrModel == null &&
                          models.length == 1) {
                        _asr['model_id'] = models.single['id'];
                      }
                    }),
          ),
        ),
      ),
      if (_asrEnabled) ...[
        _settingRow(
          style,
          title: modelLabel,
          help: text('用于将音频转写为文本，例如 OpenAI Whisper。',
              'Transcribes audio into text, for example with OpenAI Whisper.'),
          isRequired: true,
          controlWidth: 380,
          control: Semantics(
            label: modelLabel,
            child: roundedDropdownFormField<String>(
              context: context,
              key: const ValueKey('asr_config-model'),
              initialValue: _asrModel?['id'] as String?,
              isExpanded: true,
              decoration: field,
              icon: const Icon(Icons.expand_more, size: 18),
              dropdownColor: style.surface,
              borderRadius: BorderRadius.circular(11),
              hint: Text(text('选择模型', 'Select model')),
              items: [
                for (final model in models)
                  DropdownMenuItem(
                    value: model['id'] as String,
                    child: Text(model['name'] as String,
                        overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: _busy || models.isEmpty
                  ? null
                  : (value) => setState(() => _asr['model_id'] = value),
            ),
          ),
        ),
        _settingRow(
          style,
          title: languageLabel,
          help: text(
            '可选。指定主要语种可提高部分模型的识别稳定性，留空时自动检测。',
            'Optional. A language hint can improve recognition for some models. Leave it blank for auto-detection.',
          ),
          controlWidth: 380,
          control: Semantics(
            label: languageLabel,
            child: TextFormField(
              key: const ValueKey('asr_config-language'),
              initialValue: _asr['language'] as String?,
              enabled: !_busy,
              maxLength: 32,
              textInputAction: TextInputAction.done,
              decoration: field.copyWith(
                hintText: text('例如 zh、en，留空自动检测', 'e.g. zh or en'),
                counterText: '',
              ),
              onChanged: (value) {
                _asr['language'] = value;
                if (_error != null) setState(() => _error = null);
              },
            ),
          ),
        ),
      ],
    ];
  }

  List<Widget> _questionFields(KnowledgeBaseStyle style) {
    final config = group('question_generation_config');
    final enabled = config['enabled'] == true;
    final available = _options['summary_available'] == true;
    final instructions = config['custom_instructions'] as String;
    final title = _Section.questions.label(context);
    final instructionsTitle = text('问题生成要求', 'Question instructions');
    final fieldStyle = style.label.copyWith(color: style.primary);
    return [
      Text(
        text(
          '解析文档时调用大模型为每个分块生成相关问题，提高检索召回率。启用后会增加文档解析耗时。',
          'Generate related questions for each chunk to improve retrieval recall. This adds to document parsing time.',
        ),
        style: style.label.copyWith(color: style.secondary),
      ),
      const SizedBox(height: 12),
      _settingRow(
        style,
        title: title,
        help: text(
          '每个文档分块生成的问题数量（1–10）',
          'Number of questions per chunk (1–10)',
        ),
        controlWidth: 224,
        control: Row(
          children: [
            if (enabled)
              Expanded(
                child: Semantics(
                  label: text('每个分块的问题数量', 'Questions per chunk'),
                  child: TextFormField(
                    key: const ValueKey('question_count'),
                    controller: _numbers['question_count'],
                    enabled: !_busy,
                    textAlign: TextAlign.center,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    style: fieldStyle,
                    decoration: _settingFieldDecoration(style),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              )
            else
              const Spacer(),
            const SizedBox(width: 16),
            Semantics(
              label: title,
              child: Switch(
                key: const ValueKey('generate_questions'),
                value: enabled,
                activeTrackColor: style.accent,
                activeThumbColor: Colors.white,
                inactiveTrackColor: style.border,
                inactiveThumbColor: style.surface,
                trackOutlineColor:
                    const WidgetStatePropertyAll(Colors.transparent),
                onChanged: !_busy && available
                    ? (value) => setState(() => config['enabled'] = value)
                    : null,
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 24),
      if (!available)
        Text(
          text(
            '请在知识库设置中配置摘要模型后开启。',
            'Set a summary model in the knowledge base settings to enable this option.',
          ),
          style: style.caption.copyWith(color: style.secondary),
        ),
      if (enabled) ...[
        Text(
          instructionsTitle,
          style: style.label.copyWith(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: style.primary,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          text(
            '指定问题面向的人群、场景和表达方式，系统会保持输出格式一致。',
            'Describe the audience, use case, and wording. The output format stays consistent.',
          ),
          style: style.caption.copyWith(color: style.secondary),
        ),
        const SizedBox(height: 16),
        DecoratedBox(
          decoration: BoxDecoration(
            color: style.fill,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: style.border.withValues(alpha: 0.45)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                label: instructionsTitle,
                child: TextFormField(
                  key: const ValueKey(
                    'question_generation_config-custom_instructions',
                  ),
                  initialValue: instructions,
                  enabled: !_busy,
                  minLines: 7,
                  maxLines: 7,
                  style: fieldStyle,
                  inputFormatters: [
                    FilteringTextInputFormatter.deny('\u0000'),
                    TextInputFormatter.withFunction(
                      (oldValue, newValue) => newValue.text.runes.length <=
                              _questionInstructionsLimit
                          ? newValue
                          : oldValue,
                    ),
                  ],
                  decoration: InputDecoration(
                    hintText: text(
                      '例如，生成客服用户常问的自然语言问题，避免考试题式表达…',
                      'For example, write natural customer support questions and avoid quiz-style wording…',
                    ),
                    hintStyle: style.caption.copyWith(color: style.muted),
                    contentPadding: const EdgeInsets.fromLTRB(18, 16, 18, 4),
                    border: InputBorder.none,
                  ),
                  onChanged: (value) =>
                      setState(() => config['custom_instructions'] = value),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                child: Text(
                  '${instructions.runes.length}/$_questionInstructionsLimit',
                  textAlign: TextAlign.end,
                  style: style.caption.copyWith(color: style.muted),
                ),
              ),
            ],
          ),
        ),
      ],
    ];
  }

  Widget _imageSelect(
    String label,
    String current,
    Map<String, String> choices,
    ValueChanged<String> change, {
    String? help,
  }) =>
      roundedDropdownFormField<String>(
        context: context,
        key: ValueKey('$label/$current'),
        initialValue: current,
        isExpanded: true,
        decoration: dropdownDecoration(context, label, outlined: true).copyWith(
          helperText: help,
          helperMaxLines: 3,
        ),
        items: [
          for (final entry in choices.entries)
            DropdownMenuItem(value: entry.key, child: Text(entry.value)),
        ],
        onChanged: _busy
            ? null
            : (value) {
                if (value != null) setState(() => change(value));
              },
      );

  Widget _imageField(Map<String, dynamic> field) {
    final name = field['key'] as String;
    final slot = _pipelineSlot(_imagePipeline!, name);
    final value = _imageParams[slot] ?? field['default'];
    final (label, help) = switch (name) {
      'caption_enabled' => (
          text('图片描述', 'Image caption'),
          text('生成图片内容的说明。', 'Describe image content.')
        ),
      'ocr_enabled' => (
          text('文字识别', 'Text recognition'),
          text('提取图片中的文字。', 'Extract text from images.')
        ),
      'preprocess.mode' => (
          text('文档预处理', 'Document preprocessing'),
          text('OCR 前尝试摆正并裁剪页面。处理失败时使用原图。',
              'Straighten and crop the page before OCR. Fall back to the original on failure.')
        ),
      'ocr_on_unobserved' => (
          text('图片属性观察失败时仍执行 OCR', 'Run OCR when observation fails'),
          text('无法判断图片属性时仍识别文字，避免遗漏正文。',
              'Extract text even if the image attributes could not be observed.')
        ),
      'observation.thinking_enabled' || 'caption.thinking_enabled' => (
          text('描述时开启思考', 'Enable thinking for captions'),
          text('让模型先推理再描述，可能增加处理时间。',
              'Let the model reason before describing the image. This may take longer.')
        ),
      'ocr.thinking_enabled' => (
          text('文字识别时开启思考', 'Enable thinking for OCR'),
          text('让模型先推理再提取文字，可能增加处理时间。',
              'Let the model reason before extracting text. This may take longer.')
        ),
      _ => (field['label'] as String, field['description'] as String? ?? ''),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: switch (field['type']) {
        'bool' => SwitchListTile.adaptive(
            key: ValueKey(slot),
            contentPadding: EdgeInsets.zero,
            title: Text(label),
            subtitle: Text(help),
            value: value == true,
            onChanged: _busy
                ? null
                : (value) => setState(() => _imageParams[slot] = value),
          ),
        'enum' => _imageSelect(
            label,
            value as String,
            {
              for (final choice in (field['options'] as List).cast<String>())
                choice: switch (choice) {
                  'off' => text('关闭', 'Off'),
                  'auto' => text('自动', 'Automatic'),
                  'always' => text('总是', 'Always'),
                  _ => choice,
                },
            },
            (value) => _imageParams[slot] = value,
            help: help),
        'string' => TextFormField(
            key: ValueKey(slot),
            initialValue: value?.toString(),
            enabled: !_busy,
            decoration: decoration(label).copyWith(helperText: help),
            onChanged: (value) => _imageParams[slot] = value,
          ),
        _ => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [Text(label), Text(help)],
          ),
      },
    );
  }

  List<Widget> _imageFields() {
    final config = group('vlm_config');
    final options = _imageOptions!;
    final enabled = config['enabled'] == true;
    final language = config['description_language'] as String;
    final pipeline = _selectedPipeline;
    final fields = _pipelineFields;
    final advanced = fields.where((f) => f['group'] == 'advanced');
    final notes = fields.where((f) => f['type'] == 'note');
    final vectorAvailable = options['vector_available'] == true;
    final hasModel = items('models').any((m) => m['type'] == 'VLLM');
    final embedding = options['embedding_model'] as String?;
    return [
      Text(text('为本次导入配置图片描述、文字识别和索引。',
          'Configure image descriptions, text recognition and indexing for this import.')),
      if (needs('image') && !modelReady('vlm_config'))
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Text(
            text('本批次包含图片，请开启图像处理并选择视觉模型。',
                'This batch contains images. Enable image processing and select a vision model.'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
      toggle(
        '多模态功能',
        'Multimodal processing',
        enabled,
        hasModel
            ? (value) => _enableMedia('vlm_config', 'VLLM', value, image: true)
            : null,
      ),
      if (enabled || !hasModel)
        model('vlm_config', 'VLLM',
            label: text('VLLM 视觉模型（必选）', 'Vision model (required)')),
      if (enabled) ...[
        const SizedBox(height: 16),
        _imageSelect(
          text('图片描述语言', 'Image description language'),
          language,
          {
            '': text('自动（跟随文档）', 'Automatic (follow document)'),
            'Chinese': text('简体中文', 'Simplified Chinese'),
            'English': text('英语', 'English'),
            'Korean': text('韩语', 'Korean'),
            'Russian': text('俄语', 'Russian'),
            if (!['', 'Chinese', 'English', 'Korean', 'Russian']
                .contains(language))
              language: language,
          },
          (value) => config['description_language'] = value,
        ),
        instructions('vlm_config', 'custom_instructions', '图像处理要求（可选）',
            'Image instructions (optional)'),
      ],
      instructions('chunking_config', 'table_metadata_instructions',
          '表格元数据生成要求', 'Table metadata instructions',
          maxLength: 4000,
          fallback: options['table_metadata_instructions'] as String,
          helperText: text('为 CSV 和 Excel 摘要补充业务背景和字段含义。',
              'Add business context and field meanings to CSV and Excel summaries.')),
      if (enabled) ...[
        const Divider(height: 28),
        InputDecorator(
          decoration:
              decoration(text('图像索引 Embedding 模型', 'Image embedding model')),
          child: Text(embedding == null || embedding.isEmpty
              ? text('未配置', 'Not configured')
              : embedding),
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: Text(text('本次图片向量索引', 'Index image vectors for this import')),
          subtitle: Text(vectorAvailable
              ? text('使用知识库绑定的模型生成向量。是否参与检索由知识库设置决定。',
                  'Use the library’s model. The library settings control image vector retrieval.')
              : text('需要启用知识库向量索引，并绑定支持图片输入的模型。',
                  'Requires library vector indexing and a model that accepts images.')),
          value: vectorAvailable && _imageVector,
          onChanged: _busy || !vectorAvailable
              ? null
              : (value) => setState(() => _imageVector = value),
        ),
        if (pipeline != null) ...[
          const Divider(height: 28),
          _imageSelect(
            text('图片解析方案', 'Image parsing pipeline'),
            _imagePipeline!,
            {
              for (final p in _imagePipelines)
                p['id'] as String: switch (p['id']) {
                  'default' => text('传统模式', 'Manual'),
                  'smartocr' => text('智能模式', 'Smart OCR'),
                  _ => p['name'] as String,
                },
            },
            (value) => _imagePipeline = value,
            help: _imagePipeline == 'smartocr'
                ? text('先描述图片并观察属性，再判断是否需要 OCR。',
                    'Describe and observe the image before deciding whether to run OCR.')
                : text('按需选择图片描述和文字识别。',
                    'Choose image caption and OCR as needed.'),
          ),
          const SizedBox(height: 12),
          for (final field in fields)
            if (field['type'] != 'note' && field['group'] != 'advanced')
              _imageField(field),
          if (advanced.isNotEmpty)
            ExpansionTile(
              initiallyExpanded: _showImageAdvanced,
              onExpansionChanged: (value) => _showImageAdvanced = value,
              tilePadding: EdgeInsets.zero,
              title: Text(text('高级设置', 'Advanced settings')),
              children: advanced.map(_imageField).toList(),
            ),
          if (notes.isNotEmpty || _imagePipeline == 'smartocr')
            ExpansionTile(
              initiallyExpanded: _showImageNotes,
              onExpansionChanged: (value) => _showImageNotes = value,
              tilePadding: EdgeInsets.zero,
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              title: Text(text('附加说明', 'Additional details')),
              children: [
                ...notes.map(_imageField),
                if (_imagePipeline == 'smartocr')
                  Text(text('OCR 触发条件沿用知识库设置。默认识别成段正文或图表中的文字。',
                      'OCR uses the library’s rules. By default it reads paragraph text and data visualizations.')),
              ],
            ),
        ],
      ],
    ];
  }

  void _enableMedia(String name, String kind, bool value,
      {required bool image}) {
    setState(() {
      group(name)['enabled'] = value;
      if ((_fileMode || _imageOptions != null && image) &&
          value &&
          group(name)['model_id'] == '') {
        final choices = items('models').where((m) => m['type'] == kind);
        if (choices.length == 1) group(name)['model_id'] = choices.single['id'];
      }
      if (image) _process['enable_multimodel'] = value;
    });
  }

  List<Widget> sectionFields() {
    switch (_section) {
      case _Section.tags:
        return _tagFields(KnowledgeBaseStyle.of(context));
      case _Section.parser:
        return _parserFields(KnowledgeBaseStyle.of(context));
      case _Section.chunks:
        return _chunkFields(KnowledgeBaseStyle.of(context));
      case _Section.images:
        if (_imageOptions != null) return _imageFields();
        const name = 'vlm_config';
        final choices = items('models').where((m) => m['type'] == 'VLLM');
        return [
          Text(
            _fileMode
                ? text('使用视觉模型理解图片，也可识别文档中的配图。',
                    'Use a vision model to read images, including images in documents.')
                : text('识别网页中的图片内容并生成描述。',
                    'Read images in the web page and generate descriptions.'),
          ),
          if (needs('image') && !modelReady(name))
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                text('本批次包含图片，请开启图像处理并选择视觉模型。',
                    'This batch contains images. Enable image processing and select a vision model.'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          toggle(
            '启用图像处理',
            'Enable image processing',
            group(name)['enabled'] == true,
            choices.isNotEmpty
                ? (value) => setState(() {
                      group(name)['enabled'] = value;
                      if (_fileMode &&
                          value &&
                          group(name)['model_id'] == '' &&
                          choices.length == 1) {
                        group(name)['model_id'] = choices.single['id'];
                      }
                      _process['enable_multimodel'] = value;
                    })
                : null,
          ),
          if (choices.isEmpty || group(name)['enabled'] == true)
            model(name, 'VLLM'),
          if (group(name)['enabled'] == true) ...[
            instructions(
              name,
              'description_language',
              '语言（可选，如 zh、en）',
              'Language (optional, e.g. zh, en)',
              maxLength: 32,
            ),
            instructions(
              name,
              'custom_instructions',
              '图像处理要求（可选）',
              'Image instructions (optional)',
            ),
          ],
        ];
      case _Section.audio:
        return _audioFields(KnowledgeBaseStyle.of(context));
      case _Section.summary:
        return _summaryFields(KnowledgeBaseStyle.of(context));
      case _Section.questions:
        return _questionFields(KnowledgeBaseStyle.of(context));
    }
  }

  List<Widget> _summaryFields(KnowledgeBaseStyle style) {
    final title = text('生成文档摘要', 'Generate document summary');
    return [
      Text(
        text(
          '为本次导入的文档选择是否自动生成摘要。',
          'Choose whether to automatically summarize the documents in this import.',
        ),
        style: style.label.copyWith(color: style.secondary, fontSize: 15),
      ),
      const SizedBox(height: 44),
      MergeSemantics(
        child: Row(
          children: [
            Expanded(
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 318),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: style.body.copyWith(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _summaryAvailable
                            ? text(
                                '默认开启。关闭后跳过摘要生成，文档解析、索引及其他处理步骤仍按配置执行。',
                                'On by default. Turning it off skips summaries. Parsing, indexing and other processing follow your settings.',
                              )
                            : text(
                                '当前知识库未配置摘要模型。文档仍可正常解析和索引。',
                                'This knowledge base needs a summary model to generate summaries. Documents can still be parsed and indexed.',
                              ),
                        style: style.label.copyWith(color: style.secondary),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Switch(
              key: const ValueKey('import-summary-switch'),
              value: _summaryEnabled,
              activeTrackColor: style.accent,
              activeThumbColor: Colors.white,
              inactiveTrackColor: style.border,
              inactiveThumbColor: style.surface,
              trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
              onChanged: _summaryAvailable && !_busy
                  ? (value) => setState(() => _process['summary_enabled'] = value)
                  : null,
            ),
          ],
        ),
      ),
    ];
  }

  Widget _panelHeader(Widget title, KnowledgeBaseStyle style) {
    return Container(
      constraints: const BoxConstraints(minHeight: 62),
      padding: const EdgeInsets.only(left: 21, right: 10),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: style.border.withValues(alpha: 0.48)),
        ),
      ),
      alignment: Alignment.centerLeft,
      child: title,
    );
  }

  void _editUrl({bool clear = false}) {
    if (clear) _url.clear();
    setState(() {
      _confirmedUrl = null;
      _error = null;
    });
  }

  Widget _uploadList(KnowledgeBaseStyle style) {
    final count = _fileMode ? _files.length : 1;
    final headingStyle = style.title.copyWith(fontWeight: FontWeight.w600);
    return ColoredBox(
      color: style.isDark ? AppFlowyPrimitiveTokens.neutralBlack20 : style.fill,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _panelHeader(
            Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          text('上传确认', 'Confirm upload'),
                          style: headingStyle,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        constraints: const BoxConstraints(minWidth: 36),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: style.primary.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          '$count',
                          style: style.label.copyWith(
                            color: style.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                AFIconButton(
                  tooltip: _fileMode
                      ? text('继续添加文件', 'Add more files')
                      : text('修改网页地址', 'Edit web address'),
                  onPressed: _busy ? null : (_fileMode ? _pickFiles : _editUrl),
                  icon: Icon(
                    _fileMode ? Icons.note_add_outlined : Icons.edit_outlined,
                    size: 22,
                  ),
                  color: style.primary,
                ),
              ],
            ),
            style,
          ),
          Expanded(
            child: ListView(
              key: const ValueKey('upload-confirmation-sources'),
              primary: false,
              padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
              children: [
                if (!_fileMode)
                  Material(
                    color: style.primary.withValues(alpha: 0.05),
                    borderRadius: BorderRadius.circular(11),
                    child: ListTile(
                      dense: true,
                      minTileHeight: 66,
                      minLeadingWidth: 18,
                      horizontalTitleGap: 10,
                      contentPadding: const EdgeInsets.only(left: 11, right: 2),
                      leading: Icon(Icons.link, size: 19, color: style.muted),
                      title: Tooltip(
                        message: _confirmedUrl!,
                        child: Text(
                          _confirmedUrl!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: style.label.copyWith(
                            color: style.primary,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      subtitle: Text('URL', style: style.caption),
                      trailing: AFIconButton(
                        tooltip: text('移除网址', 'Remove web address'),
                        onPressed: _busy ? null : () => _editUrl(clear: true),
                        icon: const Icon(Icons.close, size: 15),
                        color: style.muted,
                      ),
                    ),
                  )
                else if (_files.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      text('添加文档、图片或音频。单个文件最多 $_maxFileMB MB，不支持视频。',
                          'Add documents, images or audio. Up to $_maxFileMB MB per file. Video is not supported.'),
                      style: style.label,
                    ),
                  )
                else
                  for (final file in _files)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: _fileRow(file, inQueue: true),
                    ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _fileRow(PlatformFile file, {bool inQueue = false}) {
    final style = KnowledgeBaseStyle.of(context);
    final error = _fileProblem(file) ??
        (_submitted.containsKey(file) ? null : audioModelProblem(file)) ??
        _uploadErrors[file];
    final done = _submitted[file];
    final duplicate = _duplicates.contains(file);
    final uploading = _current == file;
    final waiting = _current != null && done == null && error == null;
    final size = file.size < 1024
        ? '${file.size} B'
        : file.size < 1024 * 1024
            ? '${(file.size / 1024).toStringAsFixed(2)} KB'
            : '${(file.size / (1024 * 1024)).toStringAsFixed(2)} MB';
    return ListTile(
      dense: true,
      minTileHeight: inQueue ? 66 : null,
      minLeadingWidth: 18,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
      horizontalTitleGap: 10,
      contentPadding: const EdgeInsets.only(left: 12, right: 2),
      leading: Icon(
        switch (format(extension(file))?['kind']) {
          'image' => Icons.image_outlined,
          'audio' => Icons.volume_up_outlined,
          _ => Icons.description_outlined,
        },
        size: 18,
        color: style.muted,
      ),
      title: Tooltip(
        message: file.name,
        child: Text(
          file.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style.label.copyWith(
            color: style.primary,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
      subtitle: Text(
        error ??
            done ??
            (uploading
                ? text('正在上传…', 'Uploading…')
                : waiting
                    ? text('等待上传', 'Waiting')
                    : size),
        style: style.caption.copyWith(
          color: error == null && !duplicate
              ? style.muted
              : Theme.of(context).colorScheme.error,
        ),
      ),
      trailing: done != null
          ? duplicate
              ? Icon(Icons.info_outline,
                  color: Theme.of(context).colorScheme.error, size: 18)
              : const Icon(Icons.check_circle, color: Colors.green, size: 18)
          : uploading
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : AFIconButton(
                  tooltip: text('移除文件', 'Remove file'),
                  visualDensity: VisualDensity.compact,
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                            _files.remove(file);
                            _uploadErrors.remove(file);
                            if (_results && _files.length == _successes) {
                              _close();
                            }
                          }),
                  icon: const Icon(Icons.close, size: 15),
                  color: style.muted,
                ),
    );
  }

  Widget _parsingNavigation(KnowledgeBaseStyle style) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _panelHeader(
          Text(
            text('解析配置', 'Parsing settings'),
            style: style.title.copyWith(fontWeight: FontWeight.w600),
          ),
          style,
        ),
        Expanded(
          child: ListView(
            key: const ValueKey('upload-parsing-sections'),
            primary: false,
            padding: const EdgeInsets.fromLTRB(9, 9, 9, 10),
            children: [
              for (final section in _Section.values)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: ListTile(
                    dense: true,
                    minTileHeight: 70,
                    minLeadingWidth: 20,
                    horizontalTitleGap: 12,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 15),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(11),
                    ),
                    selected: _section == section,
                    selectedTileColor: style.controlFill,
                    iconColor: style.primary,
                    selectedColor: style.accent,
                    leading: Icon(section.icon, size: 19),
                    title: Text(
                      section.label(context),
                      style: style.label.copyWith(
                        fontSize: 15,
                        color:
                            _section == section ? style.accent : style.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        status(section),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: style.caption,
                      ),
                    ),
                    onTap:
                        _busy ? null : () => setState(() => _section = section),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _parsingEditor(KnowledgeBaseStyle style, {required bool wide}) {
    return SingleChildScrollView(
      key: ValueKey(_section),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!wide) ...[
            SizedBox(height: 149, child: _uploadList(style)),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 18, 18, 0),
              child: roundedDropdownFormField<_Section>(
                context: context,
                isExpanded: true,
                initialValue: _section,
                decoration: dropdownDecoration(
                  context,
                  text('解析配置', 'Parsing settings'),
                  outlined: true,
                ),
                items: [
                  for (final section in _Section.values)
                    DropdownMenuItem(
                      value: section,
                      child: Text(
                        section.label(context),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged:
                    _busy ? null : (value) => setState(() => _section = value!),
              ),
            ),
          ],
          Padding(
            padding: wide
                ? const EdgeInsets.fromLTRB(31, 32, 29, 24)
                : const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    _section == _Section.audio
                        ? text('音频语音识别', 'Audio transcription')
                        : _section.label(context),
                    style: style.title.copyWith(
                      fontSize: 24,
                      height: 1.3,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                SizedBox(
                  height: switch (_section) {
                    _Section.tags || _Section.chunks || _Section.audio || _Section.questions || _Section.summary => 5,
                    _ => 16,
                  },
                ),
                ...sectionFields(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _confirmationFooter(KnowledgeBaseStyle style, bool wide) {
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(10),
    );
    return Container(
      padding: wide
          ? const EdgeInsets.fromLTRB(23, 14, 38, 14)
          : const EdgeInsets.fromLTRB(14, 10, 14, 10),
      constraints: BoxConstraints(minHeight: wide ? 77 : 0),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: style.border.withValues(alpha: 0.55)),
        ),
      ),
      alignment: Alignment.centerRight,
      child: Wrap(
        alignment: WrapAlignment.end,
        spacing: wide ? 18 : 10,
        runSpacing: 8,
        children: [
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              foregroundColor: style.primary,
              side: BorderSide(color: style.border),
              shape: shape,
              minimumSize: const Size(96, 38),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: _busy ? null : _close,
            child: Text(_fileMode && _submitted.isNotEmpty
                ? text('关闭', 'Close')
                : text('取消', 'Cancel')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: KnowledgeBaseStyle.orange,
              foregroundColor: Colors.white,
              disabledBackgroundColor:
                  KnowledgeBaseStyle.orange.withValues(alpha: 0.38),
              disabledForegroundColor: Colors.white,
              shape: shape,
              minimumSize: const Size(154, 38),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: _busy ||
                    (_fileMode && !_canUploadFiles) ||
                    (!_fileMode && _needsAudio && !_audioReady)
                ? null
                : _confirm,
            child: Text(_submitLabel()),
          ),
        ],
      ),
    );
  }

  String _submitLabel() {
    if (_busy) {
      if (_current == null) return text('处理中…', 'Processing…');
      final progress = '${_completed + 1}/$_total';
      return text('正在上传 $progress', 'Uploading $progress');
    }
    if (_results) {
      final count = _pending.length;
      return text('重试失败文件 ($count)', 'Retry failed ($count)');
    }
    return text('确认上传并解析', 'Upload and parse');
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_busy && !_fileMode,
      child: _fileMode || _confirmedUrl != null
          ? _buildParsingDialog(context)
          : _buildUrlDialog(context),
    );
  }

  Widget _buildUrlDialog(BuildContext context) {
    final style = KnowledgeBaseStyle.of(context);
    final errorColor = Theme.of(context).colorScheme.error;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(9),
    );
    final inputBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(color: style.controlBorder),
    );
    final addressLabel = text('URL 地址', 'URL address');

    return Dialog(
      backgroundColor: style.dialogSurface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
          child: Form(
            key: _form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    text('导入网页', 'Import web page'),
                    style: style.body.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
                const SizedBox(height: 16),
                ExcludeSemantics(
                  child: Text(
                    addressLabel,
                    style: style.label.copyWith(
                      color: style.primary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Semantics(
                  label: addressLabel,
                  child: TextFormField(
                    controller: _url,
                    focusNode: _urlFocus,
                    autofocus: true,
                    enabled: !_busy,
                    keyboardType: TextInputType.url,
                    textInputAction: TextInputAction.done,
                    style: style.label.copyWith(color: style.primary),
                    decoration: InputDecoration(
                      hintText: 'https://example.com',
                      hintStyle: style.label.copyWith(color: style.secondary),
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      filled: true,
                      fillColor: style.controlFill,
                      border: inputBorder,
                      enabledBorder: inputBorder,
                      disabledBorder: inputBorder,
                      focusedBorder: inputBorder.copyWith(
                        borderSide: BorderSide(
                          color:
                              Color.lerp(style.muted, style.secondary, 0.25)!,
                        ),
                      ),
                      errorBorder: inputBorder.copyWith(
                        borderSide: BorderSide(color: errorColor),
                      ),
                      focusedErrorBorder: inputBorder.copyWith(
                        borderSide: BorderSide(color: errorColor, width: 1.5),
                      ),
                      errorMaxLines: 4,
                      suffixIcon: ValueListenableBuilder<TextEditingValue>(
                        valueListenable: _url,
                        builder: (context, value, _) => value.text.isEmpty
                            ? const SizedBox.shrink()
                            : AFIconButton(
                                tooltip: text('清空', 'Clear'),
                                onPressed: _busy
                                    ? null
                                    : () {
                                        _url.clear();
                                        _urlFocus.requestFocus();
                                      },
                                color: style.secondary,
                                icon: const Icon(Icons.close, size: 16),
                              ),
                      ),
                      suffixIconConstraints: const BoxConstraints(
                        minHeight: 36,
                        maxHeight: 36,
                        minWidth: 36,
                      ),
                    ),
                    validator: _validateUrl,
                    onFieldSubmitted: (_) => _confirm(),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  text(
                    '输入网页地址后，可在下一步选择解析方式。',
                    'Enter a web address to continue to parsing settings.',
                  ),
                  style: style.caption.copyWith(color: style.secondary),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      _error!,
                      style: style.caption.copyWith(color: errorColor),
                    ),
                  ),
                ],
                const SizedBox(height: 32),
                OverflowBar(
                  alignment: MainAxisAlignment.end,
                  overflowAlignment: OverflowBarAlignment.end,
                  spacing: 12,
                  overflowSpacing: 8,
                  children: [
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: style.primary,
                        side: BorderSide(
                          color: Color.lerp(style.border, style.muted, 0.2)!,
                        ),
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        minimumSize: const Size(84, 36),
                        shape: shape,
                      ),
                      onPressed: _busy ? null : _close,
                      child: Text(text('取消', 'Cancel')),
                    ),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: KnowledgeBaseStyle.orange,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        minimumSize: const Size(84, 36),
                        shape: shape,
                      ),
                      onPressed: _busy ? null : _confirm,
                      child: Text(_busy ? _submitLabel() : text('下一步', 'Next')),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String? _validateUrl(String? value) {
    final url = value?.trim() ?? '';
    final uri = Uri.tryParse(url);
    return uri != null &&
            (uri.scheme == 'http' || uri.scheme == 'https') &&
            uri.host.isNotEmpty &&
            uri.userInfo.isEmpty &&
            url.length <= 2048 &&
            !RegExp(r'\s').hasMatch(url)
        ? null
        : text(
            '请输入有效的 HTTP 或 HTTPS 网页地址',
            'Enter a valid HTTP or HTTPS web page URL',
          );
  }

  Widget _buildParsingDialog(BuildContext context) {
    if (_results || !_ready) return _buildUploadStatusDialog(context);
    final style = KnowledgeBaseStyle.of(context);
    final size = MediaQuery.sizeOf(context);
    final divider = VerticalDivider(
      width: 1,
      thickness: 1,
      color: style.isDark
          ? style.controlBorder
          : style.border.withValues(alpha: 0.55),
    );
    return Dialog(
      backgroundColor: style.dialogSurface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      insetPadding: EdgeInsets.symmetric(
        horizontal: (size.width * 0.024).clamp(12.0, 32.0),
        vertical: (size.height * 0.021).clamp(12.0, 22.0),
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 1296,
        height: 860,
        child: Form(
          key: _form,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final wide =
                  constraints.maxWidth >= 720 && constraints.maxHeight >= 390;
              final content = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_busy)
                    LinearProgressIndicator(
                      color: style.accent,
                      value: _current == null || _total == 0
                          ? null
                          : _completed / _total,
                    ),
                  Expanded(child: _parsingEditor(style, wide: wide)),
                  if (_error case final error?)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(18, 8, 18, 12),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          error,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: style.label.copyWith(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    ),
                  _confirmationFooter(style, wide),
                ],
              );
              if (!wide) return content;
              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: constraints.maxWidth * 0.238,
                    child: _uploadList(style),
                  ),
                  divider,
                  SizedBox(
                    width: (constraints.maxWidth * 0.205).clamp(154.0, 266.0),
                    child: _parsingNavigation(style),
                  ),
                  divider,
                  Expanded(child: content),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildUploadStatusDialog(BuildContext context) {
    final theme = AppFlowyTheme.maybeOf(context);
    final missing = _files.length - _successes;
    return AlertDialog(
      backgroundColor: theme?.surfaceColorScheme.layer01,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      insetPadding: const EdgeInsets.all(20),
      title: Row(
        children: [
          Expanded(
            child: Text(
              _results
                  ? text('上传结果', 'Upload results')
                  : text('上传文档确认', 'Confirm document upload'),
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          AFIconButton(
            tooltip: text('关闭', 'Close'),
            onPressed: _busy ? null : _close,
            icon: const Icon(Icons.close, size: 18),
          ),
        ],
      ),
      contentPadding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
      content: SizedBox(
        width: _results ? 500 : 980,
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_fileMode && !_ready) ...[
                if (_busy)
                  const LinearProgressIndicator()
                else
                  TextButton(
                    onPressed: _pickFiles,
                    child:
                        Text(text('重试加载解析选项', 'Retry loading parsing options')),
                  ),
              ] else if (_results) ...[
                if (_busy)
                  LinearProgressIndicator(value: _completed / _total)
                else
                  Semantics(
                      liveRegion: true,
                      child: Text(
                        text('$_successes 个文件上传成功，$missing 个未上传',
                            '$_successes uploaded, $missing not uploaded'),
                        style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: Theme.of(context).colorScheme.error),
                      )),
                const SizedBox(height: 12),
                Flexible(
                    child: ListView(shrinkWrap: true, children: [
                  for (final file in _files.where((f) =>
                      !_submitted.containsKey(f) || _duplicates.contains(f)))
                    _fileRow(file),
                  for (final file in _files.where((f) =>
                      _submitted.containsKey(f) && !_duplicates.contains(f)))
                    _fileRow(file),
                ])),
              ],
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : _close,
          child: Text(_results ? text('关闭', 'Close') : text('取消', 'Cancel')),
        ),
        if (_results && _pending.isNotEmpty)
          TextButton(
            onPressed: _busy ? null : () => setState(() => _results = false),
            child: Text(text('修改设置', 'Edit settings')),
          ),
        if (_results && _pending.isNotEmpty)
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: KnowledgeBaseStyle.orange,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            onPressed: _busy || !_canUploadFiles ? null : _confirm,
            child: Text(_submitLabel()),
          ),
      ],
    );
  }
}

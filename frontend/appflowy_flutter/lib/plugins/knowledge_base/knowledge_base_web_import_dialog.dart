import 'dart:io';

import 'package:appflowy/plugins/knowledge_base/knowledge_base_service.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_style.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:flowy_infra/file_picker/file_picker_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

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
  final _form = GlobalKey<FormState>();
  final _url = TextEditingController();
  final _numbers = <String, TextEditingController>{
    for (final name in [
      'chunk_size',
      'chunk_overlap',
      'parent_chunk_size',
      'child_chunk_size',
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
  String? audioModelProblem(PlatformFile file) {
    if (format(extension(file))?['kind'] != 'audio' ||
        !modelReady('asr_config')) return null;
    final entry = items('models')
        .where((m) =>
            m['type'] == 'ASR' && m['id'] == group('asr_config')['model_id'])
        .firstOrNull;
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

  bool get _audioReady =>
      modelReady('asr_config') &&
      _pending.every((file) => audioModelProblem(file) == null);

  Iterable<Map<String, dynamic>> parsers(String ext) => items('engines').where(
        (engine) => (engine['file_types'] as List).contains(ext),
      );
  Map<String, dynamic> _options = {};
  Map<String, dynamic> _process = {};
  _Section _section = _Section.tags;
  String? _confirmedUrl;
  String? _error;
  bool _busy = false;
  Map<String, dynamic> get _chunk => group('chunking_config');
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
      entry.value.text =
          '${entry.key == 'question_count' ? group('question_generation_config')[entry.key] : _chunk[entry.key]}';
    }
    _tags.clear();
    _section = _Section.tags;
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
              ..._process,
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
    for (final controller in _numbers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _confirm() async {
    if (_busy || !_form.currentState!.validate()) return;
    if ((_fileMode || _confirmedUrl != null) && !_validateNumbers()) return;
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
        });
      } else {
        for (final entry in _numbers.entries) {
          if (!numberEnabled(entry.key)) continue;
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
          'process_config': _process,
        });
        if (mounted) Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (mounted) setState(() => _error = kbError(context, error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool _validateNumbers() {
    for (final (name, min, max) in [
      ('chunk_size', 100, 4000),
      ('chunk_overlap', 0, 500),
      ('parent_chunk_size', 100, 20000),
      ('child_chunk_size', 100, 4000),
      ('question_count', 1, 10),
    ]) {
      if (!numberEnabled(name)) continue;
      final value = int.tryParse(_numbers[name]!.text);
      if (value == null || value < min || value > max) {
        setState(() {
          _section =
              name == 'question_count' ? _Section.questions : _Section.chunks;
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
    for (final name in ['vlm_config', 'asr_config']) {
      if (group(name)['enabled'] == true && group(name)['model_id'] == '') {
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
    return true;
  }

  InputDecoration decoration(String label) => InputDecoration(
        labelText: label,
        isDense: true,
        border: const OutlineInputBorder(),
      );
  Widget number(String name, String zh, String en) => Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: TextFormField(
          key: ValueKey(name),
          controller: _numbers[name],
          enabled: !_busy,
          keyboardType: TextInputType.number,
          decoration: decoration(text(zh, en)),
        ),
      );
  Widget instructions(
    String name,
    String field,
    String zh,
    String en, {
    int maxLength = 1000,
  }) =>
      Padding(
        padding: const EdgeInsets.only(top: 16),
        child: TextFormField(
          key: ValueKey('$name-$field'),
          initialValue: group(name)[field] as String,
          enabled: !_busy,
          maxLength: maxLength,
          minLines: 1,
          maxLines: 3,
          decoration: decoration(text(zh, en)),
          onChanged: (value) => group(name)[field] = value,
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
  Widget model(String name, String kind) {
    final models = items('models').where((m) => m['type'] == kind).toList();
    if (models.isEmpty) {
      return Text(
        text(
          '当前没有可用模型。请在模型配置中添加对应类型的模型，再重新打开此窗口。',
          'No model is available. Add the appropriate model in Model Settings, then reopen this dialog.',
        ),
      );
    }
    return DropdownButtonFormField<String>(
      key: ValueKey('$name-model'),
      isExpanded: true,
      initialValue: group(name)['model_id'] == ''
          ? null
          : group(name)['model_id'] as String,
      decoration: decoration(text('模型', 'Model')),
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
            : text('已选 ${_tags.length} 个', '${_tags.length} selected'),
        _Section.parser when _fileMode =>
          _extensions.any((ext) => !parserReady(ext))
              ? text('待配置', 'Needs attention')
              : _extensions.any(_engines.containsKey)
                  ? text('自定义', 'Custom')
                  : text('知识库默认', 'Library default'),
        _Section.parser =>
          (_process['parser_engine_rules'] as List).first['engine'] == ''
              ? text('默认', 'Default')
              : (_process['parser_engine_rules'] as List).first['engine']
                  as String,
        _Section.chunks =>
          '${_numbers['chunk_size']!.text} · ${_chunk['enable_parent_child'] == true ? text('父子分块', 'Parent-child') : text('普通分块', 'Standard')}',
        _Section.images when needs('image') && !modelReady('vlm_config') =>
          text('待配置', 'Needs attention'),
        _Section.audio when needs('audio') && !_audioReady =>
          text('待配置', 'Needs attention'),
        _Section.images => group('vlm_config')['enabled'] == true
            ? text('已开启', 'On')
            : text('未开启', 'Off'),
        _Section.audio => group('asr_config')['enabled'] == true
            ? text('已开启', 'On')
            : text('未开启', 'Off'),
        _Section.summary => _process['summary_enabled'] == true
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

  List<Widget> sectionFields() {
    switch (_section) {
      case _Section.tags:
        return [
          Text(
            text(
              _fileMode ? '为本次上传的文件添加标签，可多选。' : '为本次导入的网页选择标签，可多选。',
              _fileMode
                  ? 'Choose tags for these files (optional).'
                  : 'Choose tags for this web page (optional).',
            ),
          ),
          const SizedBox(height: 16),
          if (items('tags').isEmpty)
            Text(text('此知识库暂无标签。', 'This knowledge base has no tags.')),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final tag in items('tags'))
                FilterChip(
                  label: Text(tag['name'] as String),
                  selected: _tags.contains(tag['id']),
                  onSelected: _busy
                      ? null
                      : (selected) => setState(() {
                            if (selected) {
                              _tags.add(tag['id'] as String);
                            } else {
                              _tags.remove(tag['id']);
                            }
                          }),
                ),
            ],
          ),
        ];
      case _Section.parser:
        if (_fileMode)
          return [
            Text(text('按文件格式选择解析引擎。未修改时沿用知识库设置。',
                'Choose a parser by file type, or keep the library default.')),
            const SizedBox(height: 20),
            for (final ext in _extensions)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: DropdownButtonFormField<String>(
                  key: ValueKey('parser-$ext'),
                  initialValue: _engines[ext] ?? '',
                  isExpanded: true,
                  decoration: decoration('.$ext').copyWith(
                    errorText: parserReady(ext)
                        ? null
                        : parsers(ext).isEmpty
                            ? text('此格式暂无可用解析引擎，请联系管理员。',
                                'No parser is available for this format. Contact your administrator.')
                            : text('默认引擎不可用，请选择其他引擎。',
                                'The default parser is unavailable. Choose another.'),
                  ),
                  items: [
                    DropdownMenuItem(
                      value: '',
                      child: Text(text('知识库默认 · ${format(ext)?['engine']}',
                          'Library default · ${format(ext)?['engine']}')),
                    ),
                    for (final engine in parsers(ext))
                      DropdownMenuItem(
                          value: engine['id'] as String,
                          child: Text(engine['name'] as String)),
                  ],
                  onChanged: _busy
                      ? null
                      : (value) => setState(() {
                            if (value == null || value.isEmpty) {
                              _engines.remove(ext);
                            } else {
                              _engines[ext] = value;
                            }
                          }),
                ),
              ),
          ];
        return [
          Text(text('选择本次网页使用的解析引擎。', 'Choose the parser for this web page.')),
          const SizedBox(height: 20),
          DropdownButtonFormField<String>(
            initialValue: (_process['parser_engine_rules'] as List)
                .first['engine'] as String,
            isExpanded: true,
            decoration: decoration(text('网页解析引擎', 'Web page parser')),
            items: [
              DropdownMenuItem(
                value: '',
                child: Text(text('默认引擎', 'Default parser')),
              ),
              for (final engine in items('engines'))
                DropdownMenuItem(
                  value: engine['id'] as String,
                  child: Text(engine['name'] as String),
                ),
            ],
            onChanged: _busy
                ? null
                : (value) => setState(
                      () => (_process['parser_engine_rules'] as List)
                          .first['engine'] = value,
                    ),
          ),
        ];
      case _Section.chunks:
        return [
          DropdownButtonFormField<String>(
            initialValue: _chunk['strategy'] as String,
            isExpanded: true,
            decoration: decoration(text('拆分策略', 'Splitting strategy')),
            items: [
              for (final (value, zh, en) in const [
                ('auto', '自动拆分（推荐）', 'Automatic (recommended)'),
                ('heading', '按标题拆分', 'By heading'),
                ('heuristic', '智能段落拆分', 'By paragraph'),
                ('recursive', '递归拆分', 'Recursive'),
                ('legacy', '传统拆分', 'Legacy'),
              ])
                DropdownMenuItem(value: value, child: Text(text(zh, en))),
            ],
            onChanged: _busy
                ? null
                : (value) => setState(() => _chunk['strategy'] = value),
          ),
          const SizedBox(height: 20),
          number('chunk_size', '分块大小（字符）', 'Chunk size (characters)'),
          number('chunk_overlap', '分块重叠（字符）', 'Chunk overlap (characters)'),
          toggle(
            '父子分块',
            'Parent-child chunks',
            _chunk['enable_parent_child'] == true,
            (value) => setState(() => _chunk['enable_parent_child'] = value),
          ),
          if (_chunk['enable_parent_child'] == true) ...[
            number('parent_chunk_size', '父块大小（字符）', 'Parent size (characters)'),
            number('child_chunk_size', '子块大小（字符）', 'Child size (characters)'),
          ],
        ];
      case _Section.images:
      case _Section.audio:
        final image = _section == _Section.images;
        final name = image ? 'vlm_config' : 'asr_config';
        final kind = image ? 'VLLM' : 'ASR';
        final available = items('models').any((m) => m['type'] == kind);
        return [
          Text(
            image
                ? _fileMode
                    ? text('使用视觉模型理解图片，也可识别文档中的配图。',
                        'Use a vision model to read images, including images in documents.')
                    : text('识别网页中的图片内容并生成描述。',
                        'Read images in the web page and generate descriptions.')
                : _fileMode
                    ? text('使用语音识别模型将音频转成可检索的文字。不支持视频。',
                        'Transcribe audio into searchable text. Video is not supported.')
                    : text('对支持的音频来源进行语音识别；普通网页正文不需要开启。',
                        'Transcribe supported audio sources. Plain web text does not require this.'),
          ),
          if (needs(image ? 'image' : 'audio') && !modelReady(name))
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                image
                    ? text('本批次包含图片，请开启图像处理并选择视觉模型。',
                        'This batch contains images. Enable image processing and select a vision model.')
                    : text('本批次包含音频，请开启音频处理并选择语音识别模型。',
                        'This batch contains audio. Enable audio processing and select a speech recognition model.'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (!image && needs('audio') && modelReady(name) && !_audioReady)
            Text(text('有音频超出此模型的格式或大小限制，请更换模型或移除该文件。',
                'An audio file exceeds this model’s format or size limits. Choose another model or remove the file.')),
          toggle(
            image ? '启用图像处理' : '启用音频处理',
            image ? 'Enable image processing' : 'Enable audio processing',
            group(name)['enabled'] == true,
            available
                ? (value) => setState(() {
                      group(name)['enabled'] = value;
                      if (_fileMode && value && group(name)['model_id'] == '') {
                        final choices =
                            items('models').where((m) => m['type'] == kind);
                        if (choices.length == 1)
                          group(name)['model_id'] = choices.single['id'];
                      }
                      if (image) _process['enable_multimodel'] = value;
                    })
                : null,
          ),
          if (!available || group(name)['enabled'] == true) model(name, kind),
          if (group(name)['enabled'] == true) ...[
            instructions(
              name,
              image ? 'description_language' : 'language',
              '语言（可选，如 zh、en）',
              'Language (optional, e.g. zh, en)',
              maxLength: 32,
            ),
            if (image)
              instructions(
                name,
                'custom_instructions',
                '图像处理要求（可选）',
                'Image instructions (optional)',
              ),
          ],
        ];
      case _Section.summary:
        return [
          Text(text('解析后生成文档摘要。', 'Generate a summary after parsing.')),
          toggle(
            '生成文档摘要',
            'Generate document summary',
            _process['summary_enabled'] == true,
            _options['summary_available'] == true
                ? (value) => setState(() => _process['summary_enabled'] = value)
                : null,
          ),
          if (_options['summary_available'] != true)
            Text(
              text(
                '当前知识库未配置摘要模型。',
                'No summary model is configured for this knowledge base.',
              ),
            ),
        ];
      case _Section.questions:
        final config = group('question_generation_config');
        return [
          Text(
            text(
              '为每个分块生成检索问题，改善问答召回。',
              'Generate questions for each chunk to improve retrieval.',
            ),
          ),
          toggle(
            '生成 AI 问题',
            'Generate AI questions',
            config['enabled'] == true,
            _options['summary_available'] == true
                ? (value) => setState(() => config['enabled'] = value)
                : null,
          ),
          if (_options['summary_available'] != true)
            Text(
              text(
                '当前知识库未配置问答生成模型。',
                'No question generation model is configured.',
              ),
            ),
          if (config['enabled'] == true) ...[
            number(
              'question_count',
              '每个分块的问题数（1–10）',
              'Questions per chunk (1–10)',
            ),
            instructions(
              'question_generation_config',
              'custom_instructions',
              '问题生成要求（可选）',
              'Question instructions (optional)',
            ),
          ],
        ];
    }
  }

  Widget fileList() {
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurfaceVariant;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 4, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  text('文件 (${_files.length})', 'Files (${_files.length})'),
                  style: theme.textTheme.titleSmall,
                ),
              ),
              IconButton(
                tooltip: text('继续添加文件', 'Add more files'),
                onPressed: _busy ? null : _pickFiles,
                icon: const Icon(Icons.note_add_outlined, size: 20),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: Text(
            text('${widget.base.name} · 根目录',
                '${widget.base.name} · Root folder'),
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(color: color),
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: _files.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    text('添加文档、图片或音频。单个文件最多 $_maxFileMB MB，不支持视频。',
                        'Add documents, images or audio. Up to $_maxFileMB MB per file. Video is not supported.'),
                    style: theme.textTheme.bodySmall?.copyWith(color: color),
                  ),
                )
              : ListView(
                  children: [
                    for (final file in _files) _fileRow(file),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _fileRow(PlatformFile file) {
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
            ? '${(file.size / 1024).toStringAsFixed(1)} KB'
            : '${(file.size / (1024 * 1024)).toStringAsFixed(1)} MB';
    return ListTile(
      dense: true,
      horizontalTitleGap: 8,
      contentPadding: const EdgeInsets.only(left: 12, right: 2),
      leading: Icon(
        switch (format(extension(file))?['kind']) {
          'image' => Icons.image_outlined,
          'audio' => Icons.volume_up_outlined,
          _ => Icons.description_outlined,
        },
        size: 18,
      ),
      title: Text(file.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        error ??
            done ??
            (uploading
                ? text('正在上传…', 'Uploading…')
                : waiting
                    ? text('等待上传', 'Waiting')
                    : size),
        style: TextStyle(
            color: error == null && !duplicate
                ? null
                : Theme.of(context).colorScheme.error),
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
              : IconButton(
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
                  icon: const Icon(Icons.close, size: 16),
                ),
    );
  }

  Widget parsingContent() => LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 695;
          final color = Theme.of(context).colorScheme.onSurfaceVariant;
          final editor = SingleChildScrollView(
            key: ValueKey(_section),
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _section.label(context),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 20),
                ...sectionFields(),
              ],
            ),
          );
          if (!wide) {
            return Column(
              children: [
                if (_fileMode)
                  SizedBox(
                      height: constraints.maxHeight * 0.40, child: fileList()),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: DropdownButtonFormField<_Section>(
                    key: ValueKey('section-${_section.name}'),
                    isExpanded: true,
                    initialValue: _section,
                    decoration: decoration(text('解析配置', 'Parsing settings')),
                    items: [
                      for (final section in _Section.values)
                        DropdownMenuItem(
                          value: section,
                          child: Text(section.label(context),
                              overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: _busy
                        ? null
                        : (value) => setState(() => _section = value!),
                  ),
                ),
                Expanded(child: editor),
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_fileMode)
                SizedBox(width: 224, child: fileList())
              else
                SizedBox(
                  width: 172,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          text('上传位置', 'Destination'),
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 8),
                        Text(widget.base.name),
                        const Divider(height: 24),
                        const Icon(Icons.link, size: 18),
                        const SizedBox(height: 8),
                        SelectableText(
                          _confirmedUrl!,
                          style: TextStyle(fontSize: 12, color: color),
                        ),
                      ],
                    ),
                  ),
                ),
              const VerticalDivider(width: 1),
              SizedBox(
                width: 188,
                child: ListView(
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        text('解析配置', 'Parsing settings'),
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    for (final section in _Section.values)
                      ListTile(
                        dense: true,
                        minLeadingWidth: 18,
                        horizontalTitleGap: 10,
                        contentPadding:
                            const EdgeInsets.symmetric(horizontal: 12),
                        selected: _section == section,
                        leading: Icon(section.icon, size: 18),
                        title: Text(
                          section.label(context),
                          style: const TextStyle(fontSize: 12),
                        ),
                        subtitle: Text(
                          status(section),
                          style: TextStyle(fontSize: 11, color: color),
                        ),
                        onTap: _busy
                            ? null
                            : () => setState(() => _section = section),
                      ),
                  ],
                ),
              ),
              const VerticalDivider(width: 1),
              Expanded(child: editor),
            ],
          );
        },
      );

  String _submitLabel(bool parsing) {
    if (_busy) {
      if (_current == null) return text('处理中…', 'Processing…');
      final progress = '${_completed + 1}/$_total';
      return text('正在上传 $progress', 'Uploading $progress');
    }
    if (_fileMode) {
      final count = _pending.length;
      return _results
          ? text('重试失败文件 ($count)', 'Retry failed ($count)')
          : text('上传并解析 ($count)', 'Upload and parse ($count)');
    }
    return parsing
        ? text('确认上传并解析', 'Upload and parse')
        : text('下一步：解析配置', 'Next: parsing settings');
  }

  @override
  Widget build(BuildContext context) {
    final parsing = _fileMode || _confirmedUrl != null;
    final canUpload = _ready &&
        _pending.isNotEmpty &&
        _extensions.every(parserReady) &&
        (!needs('image') || modelReady('vlm_config')) &&
        (!needs('audio') || _audioReady);
    final theme = AppFlowyTheme.maybeOf(context);
    final missing = _files.length - _successes;
    return PopScope(
      canPop: !_busy && !_fileMode,
      child: AlertDialog(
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
                    : text(
                        parsing ? '上传文档确认' : '导入网页',
                        parsing ? 'Confirm document upload' : 'Import web page',
                      ),
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            IconButton(
              tooltip: text('关闭', 'Close'),
              onPressed: _busy ? null : _close,
              icon: const Icon(Icons.close, size: 18),
            ),
          ],
        ),
        contentPadding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        content: SizedBox(
          width: _results
              ? 500
              : parsing
                  ? 980
                  : 436,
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
                      child: Text(
                          text('重试加载解析选项', 'Retry loading parsing options')),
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
                ] else if (parsing) ...[
                  Text(
                    text(
                      '请确认本次解析设置，修改仅用于本次导入。',
                      'Review parsing settings for this import. Changes apply to this import only.',
                    ),
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (_fileMode && _busy)
                    LinearProgressIndicator(
                        value: _total == 0 ? null : _completed / _total),
                  Flexible(
                    child: SizedBox(
                      height: 540,
                      child: parsingContent(),
                    ),
                  ),
                ] else ...[
                  TextFormField(
                    controller: _url,
                    autofocus: true,
                    enabled: !_busy,
                    keyboardType: TextInputType.url,
                    textInputAction: TextInputAction.done,
                    decoration: decoration(
                      text('URL 地址', 'URL address'),
                    ).copyWith(
                      hintText: 'https://example.com',
                      suffixIcon: IconButton(
                        tooltip: text('清空', 'Clear'),
                        onPressed: _busy ? null : _url.clear,
                        icon: const Icon(Icons.close, size: 16),
                      ),
                    ),
                    validator: (value) {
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
                    },
                    onFieldSubmitted: (_) => _confirm(),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    text(
                      '下一步设置本次网页的解析方式。',
                      'Configure parsing for this web page in the next step.',
                    ),
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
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
          if (parsing && !_fileMode)
            TextButton(
              onPressed: _busy
                  ? null
                  : () => setState(() {
                        _confirmedUrl = null;
                        _error = null;
                      }),
              child: Text(text('上一步', 'Back')),
            ),
          TextButton(
            onPressed: _busy ? null : _close,
            child: Text(_results || (_fileMode && _submitted.isNotEmpty)
                ? text('关闭', 'Close')
                : text('取消', 'Cancel')),
          ),
          if (_results && _pending.isNotEmpty)
            TextButton(
                onPressed:
                    _busy ? null : () => setState(() => _results = false),
                child: Text(text('修改设置', 'Edit settings'))),
          if (!_results || _busy || _pending.isNotEmpty)
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: KnowledgeBaseStyle.orange,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
              onPressed: _busy || (_fileMode && !canUpload) ? null : _confirm,
              child: Text(_submitLabel(parsing)),
            ),
        ],
      ),
    );
  }
}

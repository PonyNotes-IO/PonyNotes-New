import 'dart:convert';
import 'dart:io';
import 'dart:async';
import 'package:appflowy/plugins/import_page/processor/custom_pdf_processor.dart';
import 'package:appflowy/shared/af_icon_button.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:appflowy/workspace/presentation/widgets/dialogs.dart';
import 'package:file_picker/file_picker.dart';
import 'package:appflowy_backend/log.dart';
import 'package:appflowy/shared/markdown_to_document.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/protobuf.dart';
import 'package:appflowy/workspace/application/settings/share/import_service.dart';
import 'package:appflowy/plugins/document/application/document_data_pb_extension.dart';
import 'package:appflowy/workspace/application/view/view_service.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart' as pdfrx_widget;
import 'package:markdown_widget/markdown_widget.dart';
import 'processor/aliyun_doc_parse_processor.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';
import 'import_service.dart' as pdf_import_service;

/// 增强的PDF导入对话框，提供多种处理模式和实时预览
class EnhancedPdfImportDialog extends StatefulWidget {
  final String parentViewId;
  final VoidCallback? onImportSuccess;
  final File? initialFile;

  const EnhancedPdfImportDialog({
    super.key,
    required this.parentViewId,
    this.onImportSuccess,
    this.initialFile,
  });

  @override
  State<EnhancedPdfImportDialog> createState() =>
      _EnhancedPdfImportDialogState();
}

class _EnhancedPdfImportDialogState extends State<EnhancedPdfImportDialog> {
  late File? _selectedFile = widget.initialFile;
  Uint8List? _pdfBytes;
  String? _extractedContent;
  String? _processingError;
  String? _processingStage;
  bool _isProcessing = false;
  PdfImportMode _importMode = PdfImportMode.professional;
  CancellationToken? _cancellationToken;

  @override
  void dispose() {
    // 清理资源：取消正在进行的任务
    _cancelProcessing();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final Size screenSize = MediaQuery.of(context).size;
    final double dialogMaxWidth = 900;
    final double dialogMaxHeight = 700;
    final double dialogWidth = screenSize.width * 0.9 > dialogMaxWidth
        ? dialogMaxWidth
        : screenSize.width * 0.9;
    final double dialogHeight = screenSize.height * 0.9 > dialogMaxHeight
        ? dialogMaxHeight
        : screenSize.height * 0.9;
    final double dialogCornerRadius = screenSize.width < 600 ? 24 : 4;

    return Dialog(
      backgroundColor: colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(dialogCornerRadius),
      ),
      clipBehavior: Clip.antiAlias,
      child: Container(
        width: dialogWidth,
        height: dialogHeight,
        color: colorScheme.surface,
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildHeader(),
            const SizedBox(height: 16),
            // _buildModeSelector(),
            // const SizedBox(height: 16),
            _buildFileSelector(),
            const SizedBox(height: 16),
            if (_selectedFile != null) ...[
              _buildProcessButton(),
              const SizedBox(height: 16),
            ],
            Expanded(
              child: _buildContentPreview(),
            ),
            const SizedBox(height: 16),
            _buildActionButtons(),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader() {
    final colorScheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Icon(Icons.picture_as_pdf, size: 32, color: colorScheme.error),
        const SizedBox(width: 12),
        Text(
          '智能PDF导入',
          style: Theme.of(context).textTheme.titleLarge?.copyWith(
                fontSize: 24,
                fontWeight: FontWeight.bold,
              ),
        ),
        const Spacer(),
        AFIconButton(
          onPressed: () {
            _cancelProcessing();
            Navigator.of(context).pop();
          },
          icon: const Icon(Icons.close),
        ),
      ],
    );
  }

  Widget _buildModeSelector() {
    final colorScheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '处理模式',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: PdfImportMode.values.map((mode) {
            return ChoiceChip(
              label: Text(mode.displayName),
              selected: _importMode == mode,
              onSelected: (selected) {
                if (selected) {
                  setState(() {
                    _importMode = mode;
                    _extractedContent = null;
                  });
                }
              },
            );
          }).toList(),
        ),
        const SizedBox(height: 8),
        Text(
          _importMode.description,
          style: TextStyle(
            fontSize: 12,
            color: colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  Widget _buildFileSelector() {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest,
        border: Border.all(color: colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '选择PDF文件',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
          ),
          const SizedBox(height: 8),
          if (_selectedFile == null)
            GestureDetector(
              onTap: _selectFile,
              child: Container(
                height: 100,
                width: double.infinity,
                decoration: BoxDecoration(
                  border: Border.all(
                    color: colorScheme.outline,
                    style: BorderStyle.solid,
                    width: 2,
                  ),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.cloud_upload,
                        size: 32, color: colorScheme.onSurfaceVariant),
                    SizedBox(height: 8),
                    Text(
                      '点击选择PDF文件',
                      style: TextStyle(color: colorScheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            )
          else
            Row(
              children: [
                Icon(Icons.picture_as_pdf, color: colorScheme.error),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    p.basename(_selectedFile!.path),
                    style: TextStyle(
                      fontWeight: FontWeight.w500,
                      color: colorScheme.onSurface,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: _selectFile,
                  child: const Text('更换文件'),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildProcessButton() {
    return SizedBox(
      width: double.infinity,
      child: ElevatedButton.icon(
        onPressed:
            _selectedFile != null && !_isProcessing ? _processFile : null,
        icon: _isProcessing
            ? const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.auto_awesome),
        label: Text(_isProcessing ? '处理中...' : '开始处理'),
        style: ElevatedButton.styleFrom(
          padding: const EdgeInsets.symmetric(vertical: 12),
        ),
      ),
    );
  }

  Widget _buildContentPreview() {
    final colorScheme = Theme.of(context).colorScheme;
    if (_processingError != null) {
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: colorScheme.errorContainer,
          border: Border.all(color: colorScheme.error.withValues(alpha: 0.45)),
          borderRadius: BorderRadius.circular(8),
        ),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.error, color: colorScheme.error),
                  SizedBox(width: 8),
                  Text(
                    '处理失败',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onErrorContainer,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                _processingError!,
                style: TextStyle(color: colorScheme.onErrorContainer),
              ),
              const SizedBox(height: 12),
              if (_buildErrorHints(_processingError!).isNotEmpty) ...[
                Text(
                  '建议：',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: colorScheme.onErrorContainer,
                  ),
                ),
                const SizedBox(height: 6),
                ..._buildErrorHints(_processingError!).map((h) => Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('• ',
                              style: TextStyle(
                                  color: colorScheme.onErrorContainer)),
                          Expanded(
                            child: Text(
                              h,
                              style: TextStyle(
                                color: colorScheme.onErrorContainer,
                              ),
                            ),
                          ),
                        ],
                      ),
                    )),
              ],
            ],
          ),
        ),
      );
    }

    if (_extractedContent == null || _extractedContent!.isEmpty) {
      String message = '选择文件并点击"开始处理"来预览提取的内容';
      if (_isProcessing) {
        message = _processingStage ?? '正在处理中，请稍候...';
      }
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                _isProcessing ? Icons.hourglass_empty : Icons.preview,
                size: 48,
                color: colorScheme.onSurfaceVariant,
              ),
              const SizedBox(height: 16),
              Text(
                message,
                style: TextStyle(color: colorScheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              '提取内容预览',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
            ),
            const Spacer(),
            if (_pdfBytes != null && _extractedContent != null)
              TextButton.icon(
                onPressed: _showHybridPreview,
                icon: const Icon(Icons.preview),
                label: const Text('混合预览'),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Expanded(
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              border: Border.all(color: colorScheme.outlineVariant),
              borderRadius: BorderRadius.circular(8),
              color: colorScheme.surface,
            ),
            child: SingleChildScrollView(
              padding: EdgeInsets.zero,
              child: MarkdownWidget(
                data: _extractedContent!,
                shrinkWrap: true,
                selectable: true,
                config: Theme.of(context).brightness == Brightness.dark
                    ? MarkdownConfig.darkConfig
                    : MarkdownConfig.defaultConfig,
              ),
            ),
          ),
        ),
      ],
    );
  }

  List<String> _buildErrorHints(String message) {
    final lower = message.toLowerCase();
    final hints = <String>[];
    if (lower.contains('未授权') || lower.contains('401')) {
      hints.add('请先登录 AppFlowy Cloud，然后重试导入。');
    }
    if (lower.contains('权限不足') || lower.contains('403')) {
      hints.add('确认当前登录账号对文件存储有权限。');
      hints.add(
          '若使用反向代理，请放行 Authorization 头到 /api/file_storage/**，并允许 PUT/POST。');
      hints.add('确保 APPFLOWY_CLOUD_URL 指向正确的 Cloud 根地址（含 http/https）。');
    }
    if (lower.contains('过大') || lower.contains('413')) {
      hints.add('减小 PDF 文件体积，或在反向代理上增大 client_max_body_size。');
    }
    if (lower.contains('服务器错误') || RegExp(r'\b5\d{2}\b').hasMatch(lower)) {
      hints.add('服务器暂时不可用，请稍后重试或检查 Cloud 服务端日志。');
    }
    return hints;
  }

  Widget _buildActionButtons() {
    return Row(
      children: [
        TextButton(
          onPressed: () {
            _cancelProcessing();
            Navigator.of(context).pop();
          },
          child: const Text('取消'),
        ),
        const SizedBox(width: 8),
        if (_isProcessing)
          ElevatedButton(
            onPressed: () {
              _cancelProcessing();
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.orange,
            ),
            child: const Text('取消处理'),
          )
        else
          ElevatedButton(
            onPressed: _extractedContent != null ? _importDocument : null,
            child: const Text('导入文档'),
          ),
      ],
    );
  }

  /// Cancel current processing task
  void _cancelProcessing() {
    if (_isProcessing && _cancellationToken != null) {
      _cancellationToken!.cancel();
      setState(() {
        _isProcessing = false;
        _processingStage = null;
        _processingError = '处理已取消';
      });
      Log.info('PDF处理任务已取消');
    }
  }

  Future<void> _selectFile() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf'],
        withData: false,
      );

      if (result != null && result.files.isNotEmpty) {
        final file = File(result.files.first.path!);

        // 检查文件大小（使用阿里云API限制：20MB）
        final fileSize = await file.length();
        if (!AliyunDocParseProcessor.isFileSizeValid(fileSize)) {
          final fileSizeStr = _formatFileSize(fileSize);
          final maxSizeStr =
              _formatFileSize(AliyunDocParseProcessor.maxFileSize);
          showToastNotification(
            message:
                '文件大小超过限制（最大$maxSizeStr），当前文件大小：$fileSizeStr。请压缩文件或使用较小的文件。',
            type: ToastificationType.error,
          );
          return;
        }

        setState(() {
          _selectedFile = file;
          _extractedContent = null;
          _processingError = null;
          _processingStage = null;
        });
      }
    } catch (e) {
      Log.error('Failed to select PDF file: $e');
      showToastNotification(
        message: '选择文件失败: $e',
        type: ToastificationType.error,
      );
    }
  }

  String _formatFileSize(int bytes) {
    if (bytes < 1024) {
      return '${bytes}B';
    } else if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)}KB';
    } else {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)}MB';
    }
  }

  Future<void> _processFile() async {
    if (_selectedFile == null) return;

    final stopwatch = Stopwatch()..start();
    // 创建新的取消令牌
    _cancellationToken = CancellationToken();

    setState(() {
      _isProcessing = true;
      _processingError = null;
      _extractedContent = null;
      _processingStage = '正在读取PDF...';
    });

    // 读取PDF文件bytes用于混合预览
    Uint8List? pdfBytes;
    try {
      pdfBytes = await _selectedFile!.readAsBytes();
    } catch (e) {
      Log.warn('Failed to read PDF bytes: $e');
    }

    // 用户可能在读取大文件期间点击了取消，不能让后续状态更新重新进入处理中。
    if (!mounted || _cancellationToken?.isCancelled == true) return;

    setState(() {
      _isProcessing = true;
      _processingError = null;
      _extractedContent = null; // 重置提取内容
      _pdfBytes = pdfBytes; // 设置PDF bytes
      _processingStage =
          Platform.isAndroid || Platform.isIOS ? '正在本地提取文本...' : '正在处理PDF...';
    });

    try {
      // Android 沿用 iOS 的本地优先策略；其他平台继续保留原有 OCR 优先行为。
      final preferLocalText = Platform.isAndroid || Platform.isIOS;
      final localContent =
          preferLocalText ? await _extractLocalText(pdfBytes) : null;
      String? content = localContent;
      if (_hasUsableLocalText(content)) {
        Log.info(
          'PDF本地文本提取成功: fileSize=${pdfBytes?.length ?? 0}, '
          'textLength=${content!.length}, elapsedMs=${stopwatch.elapsedMilliseconds}',
        );
      } else {
        if (mounted) {
          setState(() {
            _processingStage = '正在识别扫描内容，请稍候...';
          });
        }
        Log.info(
          'PDF本地文本不足，开始远程OCR: fileSize=${pdfBytes?.length ?? 0}, '
          'elapsedMs=${stopwatch.elapsedMilliseconds}',
        );

        final content1 = await CustomPdfProcessor.extractTextOcr(_selectedFile!,
            cancellationToken: _cancellationToken);
        if (content1 != null) {
          content = content1['text']?.toString();
          final pages = content1['pages'];
          final engine = content1['engine']?.toString() ?? 'unknown';

          Log.info(
            'PDF OCR提取结果: pages=$pages, engine=$engine, '
            'textLength=${content?.length ?? 0}, '
            'elapsedMs=${stopwatch.elapsedMilliseconds}',
          );
        } else {
          Log.warn('PDF OCR提取返回null');
        }

        // OCR 失败或返回空文本时保留本地提取结果；Android 和 iOS 已在前面
        // 完成解析，因此不会重复解析同一份大文件。
        if (content == null || content.trim().isEmpty) {
          content = preferLocalText
              ? localContent
              : await _extractLocalText(pdfBytes);
        }
      }
      // 检查是否已取消
      if (_cancellationToken?.isCancelled ?? false) {
        if (mounted) {
          setState(() {
            _isProcessing = false;
            _processingStage = null;
            _processingError = '处理已取消';
          });
        }
        return;
      }

      // 验证内容是否为空
      if (content == null || content.trim().isEmpty) {
        Log.warn('Extracted content is empty');
        if (mounted) {
          setState(() {
            _isProcessing = false;
            _processingStage = null;
            _processingError = '提取的内容为空，请检查PDF文件是否包含文本内容';
          });
        }
        return;
      }

      if (mounted) {
        setState(() {
          _extractedContent = content;
          _isProcessing = false;
          _processingStage = null;
        });
        Log.info(
          'Content preview updated, length: ${content.length}, '
          'elapsedMs=${stopwatch.elapsedMilliseconds}',
        );
      }
    } catch (e) {
      // 如果是取消操作，不记录错误
      if (e.toString().contains('已取消') || e.toString().contains('取消')) {
        if (mounted) {
          setState(() {
            _isProcessing = false;
            _processingStage = null;
            _processingError = '处理已取消';
          });
        }
        return;
      }

      Log.error('Failed to process PDF: $e');
      if (mounted) {
        setState(() {
          _processingError = 'PDF处理失败: $e';
          _isProcessing = false;
          _processingStage = null;
        });
      }
    } finally {
      _cancellationToken = null;
      stopwatch.stop();
    }
  }

  /// 从已读入的 PDF 字节中提取可复制文本，普通文本 PDF 无需等待远程 OCR。
  Future<String?> _extractLocalText(Uint8List? bytes) async {
    if (bytes == null || bytes.isEmpty) return null;

    try {
      return await compute(_extractPdfTextInIsolate, bytes);
    } catch (e) {
      Log.warn('PDF本地文本提取失败，将继续使用远程OCR: $e');
      return null;
    }
  }

  bool _hasUsableLocalText(String? content) {
    // 过滤扫描 PDF 可能携带的极少量元数据或不可用字符，避免误跳过 OCR。
    return content != null && content.trim().length >= 20;
  }

  void _showHybridPreview() {
    if (_pdfBytes != null && _extractedContent != null) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (context) => PdfHybridPreviewScreen(
            pdfBytes: _pdfBytes!,
            extractedText: _extractedContent!,
            fileName: p.basenameWithoutExtension(_selectedFile!.path),
          ),
        ),
      );
    }
  }

  Future<void> _importDocument() async {
    if (_extractedContent == null) return;

    try {
      final fileName = p.basenameWithoutExtension(_selectedFile!.path);

      // 将Markdown转换为Document格式
      final document = customMarkdownToDocument(_extractedContent!);
      final documentBytes =
          DocumentDataPBFromTo.fromDocument(document)?.writeToBuffer();

      if (documentBytes != null) {
        final importValues = [
          ImportItemPayloadPB.create()
            ..name = fileName
            ..data = documentBytes
            ..viewLayout = ViewLayoutPB.Document
            ..importType = ImportTypePB.Markdown,
        ];

        final importResult = await ImportBackendService.importPages(
            widget.parentViewId, importValues);

        importResult.fold(
          (views) async {
            // 将导入的文件移动到列表首位
            for (final view in views.items) {
              await ViewBackendService.moveViewV2(
                viewId: view.id,
                newParentId: widget.parentViewId,
                prevViewId: null, // null 表示移动到列表开头
              );
            }

            if (mounted) {
              showToastNotification(
                message: '成功导入PDF文档: $fileName',
                type: ToastificationType.success,
              );
              Navigator.of(context).pop();
              widget.onImportSuccess?.call();
            }
          },
          (error) {
            if (mounted) {
              showToastNotification(
                message: '导入失败: $error',
                type: ToastificationType.error,
              );
            }
          },
        );
      }
    } catch (e) {
      Log.error('Failed to import PDF document: $e');
      if (mounted) {
        showToastNotification(
          message: '导入失败: $e',
          type: ToastificationType.error,
        );
      }
    }
  }
}

/// 在后台 isolate 中解析 PDF，避免大文件解析阻塞 iOS 主线程。
String? _extractPdfTextInIsolate(Uint8List bytes) {
  final document = PdfDocument(inputBytes: bytes);
  try {
    final rawText = PdfTextExtractor(document).extractText();
    final cleanedText = pdf_import_service.ImportService.cleanPdfText(rawText);
    return cleanedText.trim().isEmpty ? null : cleanedText;
  } finally {
    document.dispose();
  }
}

enum PdfImportMode {
  professional('专业模式', '智能识别文档结构，保持格式和层次'),
  advanced('高级模式', '深度分析内容，优化表格和列表'),
  ocr('OCR模式', '图像文字识别，适用于扫描文档'),
  visual('视觉模式', '保持视觉布局，适用于复杂排版');

  const PdfImportMode(this.displayName, this.description);

  final String displayName;
  final String description;
}

/// PDF混合预览屏幕
class PdfHybridPreviewScreen extends StatefulWidget {
  final Uint8List pdfBytes;
  final String extractedText;
  final String fileName;

  const PdfHybridPreviewScreen({
    super.key,
    required this.pdfBytes,
    required this.extractedText,
    required this.fileName,
  });

  @override
  State<PdfHybridPreviewScreen> createState() => _PdfHybridPreviewScreenState();
}

class _PdfHybridPreviewScreenState extends State<PdfHybridPreviewScreen> {
  final pdfrx_widget.PdfViewerController _pdfController =
      pdfrx_widget.PdfViewerController();
  bool _isLoading = true;
  String? _error;
  int _currentPage = 1;
  int? _totalPages;
  double _zoom = 1.0;
  bool _showControls = true;

  @override
  void initState() {
    super.initState();
    _initializePdf();
  }

  Future<void> _initializePdf() async {
    try {
      setState(() {
        _isLoading = false;
      });

      Log.info('PDF混合预览初始化成功: ${widget.fileName}');
    } catch (e) {
      Log.error('PDF混合预览初始化失败: $e');
      setState(() {
        _error = 'PDF加载失败: $e';
        _isLoading = false;
      });
    }
  }

  @override
  void dispose() {
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text('混合预览: ${widget.fileName}'),
        leading: ModalRoute.of(context)?.impliesAppBarDismissal == true
            ? const AFBackButton()
            : null,
        actions: [
          AFIconButton(
            onPressed: () {
              setState(() {
                _showControls = !_showControls;
              });
            },
            icon: Icon(_showControls ? Icons.visibility_off : Icons.visibility),
            tooltip: _showControls ? '隐藏控制栏' : '显示控制栏',
          ),
          AFIconButton(
            onPressed: () {
              // TODO: 实现保存功能
            },
            icon: const Icon(Icons.save),
            tooltip: '保存',
          ),
        ],
      ),
      body: Row(
        children: [
          // PDF原文显示
          Expanded(
            flex: 1,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  color: colorScheme.surfaceContainerHighest,
                  child: Row(
                    children: [
                      Icon(Icons.picture_as_pdf, color: colorScheme.error),
                      const SizedBox(width: 8),
                      Text('原文档',
                          style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: colorScheme.onSurface)),
                      const Spacer(),
                      if (_showControls && !_isLoading && _error == null) ...[
                        AFIconButton(
                          onPressed: () => _pdfController.goToPage(
                              pageNumber: (_currentPage - 1)
                                  .clamp(1, _totalPages ?? 1)),
                          icon: const Icon(Icons.chevron_left),
                          tooltip: '上一页',
                        ),
                        Text('$_currentPage / ${_totalPages ?? 0}'),
                        AFIconButton(
                          onPressed: () => _pdfController.goToPage(
                              pageNumber: (_currentPage + 1)
                                  .clamp(1, _totalPages ?? 1)),
                          icon: const Icon(Icons.chevron_right),
                          tooltip: '下一页',
                        ),
                        const SizedBox(width: 8),
                        AFIconButton(
                          onPressed: _zoom > 0.5
                              ? () => setState(() => _zoom -= 0.1)
                              : null,
                          icon: const Icon(Icons.zoom_out),
                          tooltip: '缩小',
                        ),
                        Text('${(_zoom * 100).toInt()}%'),
                        AFIconButton(
                          onPressed: _zoom < 3.0
                              ? () => setState(() => _zoom += 0.1)
                              : null,
                          icon: const Icon(Icons.zoom_in),
                          tooltip: '放大',
                        ),
                      ],
                    ],
                  ),
                ),
                Expanded(
                  child: Container(
                    color: colorScheme.surface,
                    child: _buildPdfViewer(),
                  ),
                ),
                if (_showControls && !_isLoading && _error == null)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    color: colorScheme.surfaceContainer,
                    child: Row(
                      children: [
                        const Icon(Icons.info_outline, size: 16),
                        const SizedBox(width: 4),
                        Text('PDF文档: ${widget.fileName}'),
                        const Spacer(),
                        Text('总页数: $_totalPages'),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          Container(
            width: 1,
            color: colorScheme.outlineVariant,
          ),
          // 提取文本显示
          Expanded(
            flex: 1,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  color: colorScheme.surfaceContainerHighest,
                  child: Row(
                    children: [
                      Icon(Icons.text_fields, color: Colors.blue),
                      SizedBox(width: 8),
                      Text('解析结果 (Markdown)',
                          style: TextStyle(fontWeight: FontWeight.w600)),
                    ],
                  ),
                ),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    child: _buildMarkdownViewer(),
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  color: colorScheme.primaryContainer,
                  child: Row(
                    children: [
                      Icon(Icons.text_fields,
                          size: 16, color: colorScheme.primary),
                      const SizedBox(width: 4),
                      Text('Markdown解析结果'),
                      const Spacer(),
                      Text('字符数: ${widget.extractedText.length}'),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPdfViewer() {
    final colorScheme = Theme.of(context).colorScheme;
    if (_isLoading) {
      return const Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 16),
            Text('正在加载PDF...'),
          ],
        ),
      );
    }

    if (_error != null) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.error_outline, size: 48, color: colorScheme.error),
            const SizedBox(height: 16),
            Text(
              _error!,
              style: TextStyle(color: colorScheme.error),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: () => _initializePdf(),
              child: const Text('重试'),
            ),
          ],
        ),
      );
    }

    return Transform.scale(
      scale: _zoom,
      child: pdfrx_widget.PdfViewer.data(
        widget.pdfBytes,
        sourceName: widget.fileName,
        controller: _pdfController,
        params: pdfrx_widget.PdfViewerParams(
          onViewerReady: (document, controller) {
            setState(() {
              _totalPages = document.pages.length;
            });
            Log.debug('PDF文档在混合预览中加载: ${document.pages.length} 页');
          },
          onPageChanged: (pageNumber) {
            setState(() {
              _currentPage = pageNumber ?? 1;
            });
          },
        ),
      ),
    );
  }

  Widget _buildMarkdownViewer() {
    return MarkdownWidget(
      data: widget.extractedText,
      shrinkWrap: true,
      selectable: true,
      config: Theme.of(context).brightness == Brightness.dark
          ? MarkdownConfig.darkConfig
          : MarkdownConfig.defaultConfig,
    );
  }
}

part of 'knowledge_base_data_source_editor.dart';

enum _WorkspaceSyncStep { credentials, scope, policy }

extension on _KnowledgeBaseDataSourceEditorState {
  static const _orange = Color(0xFFFF3800);

  bool get _dark => Theme.of(context).brightness == Brightness.dark;
  Color get _ink =>
      _dark ? Theme.of(context).colorScheme.onSurface : const Color(0xFF333333);
  Color get _muted => _dark
      ? Theme.of(context).colorScheme.onSurfaceVariant
      : const Color(0xFF767676);
  Color get _line =>
      _dark ? _ink.withValues(alpha: 0.14) : const Color(0xFFE9E9E9);
  Color get _accent => _dark ? const Color(0xFFFF9A7A) : _orange;
  Color get _fieldError =>
      _dark ? const Color(0xFFFF9B95) : const Color(0xFFB42318);
  bool get _editing => widget.source != null;
  bool get _workspaceNeedsCredentials =>
      !_hasSavedCredentials || _replaceCredentials;
  bool get _pickingScope =>
      _type != 'gitlab' && _workspaceStep == _WorkspaceSyncStep.scope;
  bool get _compact => MediaQuery.sizeOf(context).width < 480;

  TextStyle _typeStyle(double size, {Color? color, bool strong = false}) =>
      (Theme.of(context).textTheme.bodyMedium ?? const TextStyle()).copyWith(
        fontSize: size,
        height: 1.4,
        color: color ?? _ink,
        fontWeight: strong ? FontWeight.w600 : FontWeight.w400,
      );

  List<String> get _stepLabels => [
        text('选择类型', 'Choose type'),
        text('配置凭证', 'Credentials'),
        text('选择范围', 'Choose scope'),
        text('同步策略', 'Sync policy'),
      ];

  void _go(_WorkspaceSyncStep step) {
    FocusScope.of(context).unfocus();
    // The asynchronous save paths are already rebuilding when they finish.
    _workspaceStep = step;
    _error = null;
    _notice = null;
    _visibleCredentials.clear();
    _workspaceConnectionPassed = null;
  }

  Widget _buildWorkspaceDialog() => PopScope(
        canPop: !_busy,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final inset = constraints.maxWidth < 440 ? 16.0 : 26.0;
            final bodyPadding =
                EdgeInsets.symmetric(vertical: _compact ? 16 : 24);
            return Padding(
              padding: EdgeInsets.all(inset),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _workspaceHeader(),
                  const SizedBox(height: 20),
                  Divider(height: 1, color: _line),
                  _workspaceStepper(),
                  Divider(height: 1, color: _line),
                  Expanded(
                    child: _pickingScope
                        ? Padding(
                            padding: EdgeInsets.only(
                              top: _compact ? 16 : 25,
                              bottom: 8,
                            ),
                            child: _workspaceScopePicker(),
                          )
                        : SingleChildScrollView(
                            key:
                                ValueKey((_workspaceStep, _replaceCredentials)),
                            padding: bodyPadding,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: _workspaceBody(),
                            ),
                          ),
                  ),
                  if (_busy)
                    LinearProgressIndicator(
                      minHeight: 2,
                      color: _accent,
                      backgroundColor: _line,
                    ),
                  if (_error ?? _notice case final message?)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          message,
                          style: _typeStyle(
                            12,
                            color: _error == null ? _ink : _fieldError,
                          ),
                        ),
                      ),
                    ),
                  const SizedBox(height: 8),
                  _workspaceFooter(),
                ],
              ),
            );
          },
        ),
      );

  Widget _workspaceHeader() => Row(
        children: [
          widget.workspaceLogo!,
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    _editing
                        ? text('编辑数据源', 'Edit data source')
                        : text('添加数据源', 'Add data source'),
                    style: _typeStyle(16, strong: true),
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  _stepLabels[_workspaceStep.index + 1],
                  style: _typeStyle(14),
                ),
              ],
            ),
          ),
        ],
      );

  Widget _workspaceStepper() => Padding(
        padding: EdgeInsets.symmetric(vertical: _compact ? 12 : 17),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxWidth < 430;
            final items = [
              for (final (index, label) in _stepLabels.indexed)
                _workspaceStepperItem(index, label, compact: compact),
            ];
            return compact
                ? Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: items,
                  )
                : Wrap(spacing: 20.5, runSpacing: 8, children: items);
          },
        ),
      );

  Widget _workspaceStepperItem(
    int index,
    String label, {
    required bool compact,
  }) {
    final active = index == _workspaceStep.index + 1;
    final completed = index < _workspaceStep.index + 1;
    final canNavigate = _editing && !_busy && index > 0 && !active;
    final item = ConstrainedBox(
      constraints: BoxConstraints(minWidth: compact ? 0 : 115),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 31,
            height: 31,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: active
                  ? _orange
                  : completed
                      ? _accent.withValues(alpha: 0.07)
                      : null,
              border: completed || active ? null : Border.all(color: _line),
            ),
            child: completed
                ? Icon(Icons.check, size: 18, color: _accent)
                : Text(
                    '${index + 1}',
                    style: _typeStyle(
                      14,
                      color: active ? Colors.white : _muted,
                      strong: true,
                    ),
                  ),
          ),
          if (!compact) ...[
            const SizedBox(width: 7),
            Text(
              label,
              style: _typeStyle(
                14,
                color: active
                    ? _accent
                    : completed
                        ? _ink
                        : _muted,
                strong: active || completed,
              ),
            ),
          ],
        ],
      ),
    );
    return Semantics(
      key: ValueKey('workspace-step-${index + 1}'),
      selected: active,
      button: canNavigate,
      label: '${index + 1}. $label',
      child: canNavigate
          ? InkWell(
              borderRadius: BorderRadius.circular(16),
              hoverColor: _ink.withValues(alpha: 0.06),
              focusColor: _ink.withValues(alpha: 0.14),
              onTap: () => _openWorkspaceEditStep(
                _WorkspaceSyncStep.values[index - 1],
              ),
              child: ExcludeSemantics(child: item),
            )
          : ExcludeSemantics(child: item),
    );
  }

  void _openWorkspaceEditStep(_WorkspaceSyncStep step) {
    _updateWorkspace(() {
      if (_workspaceStep == _WorkspaceSyncStep.credentials) {
        _clearCredentialInputs();
      }
      _go(step);
      _replaceCredentials = false;
    });
  }

  Widget _workspaceField(
    String label, {
    required bool required,
    required Widget input,
  }) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text.rich(
            TextSpan(
              children: [
                if (required)
                  TextSpan(text: '* ', style: TextStyle(color: _accent)),
                TextSpan(text: label),
              ],
            ),
            style: _typeStyle(14, strong: true),
          ),
          const SizedBox(height: 8),
          DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              boxShadow: _dark
                  ? null
                  : const [
                      BoxShadow(
                        color: Color(0x0D000000),
                        offset: Offset(0, 2),
                        blurRadius: 10,
                      ),
                    ],
            ),
            child: input,
          ),
        ],
      );

  InputDecoration _workspaceDecoration(String hint, String? secretKey) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(
        color: _dark ? _line : const Color(0xFFF0F0F0),
        width: MediaQuery.devicePixelRatioOf(context) >= 2 ? 0.5 : 1,
      ),
    );
    final hidden = !_visibleCredentials.contains(secretKey);
    return InputDecoration(
      hintText: hint,
      hintStyle: _typeStyle(12, color: _muted),
      isDense: true,
      filled: true,
      fillColor: _dark ? Theme.of(context).colorScheme.surface : Colors.white,
      hoverColor: _ink.withValues(alpha: 0.045),
      errorStyle: _typeStyle(12, color: _fieldError),
      contentPadding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
      border: border,
      enabledBorder: border,
      disabledBorder: border,
      focusedBorder: border.copyWith(
        borderSide: BorderSide(color: _ink.withValues(alpha: 0.48)),
      ),
      errorBorder: border.copyWith(
        borderSide: BorderSide(color: _fieldError.withValues(alpha: 0.72)),
      ),
      focusedErrorBorder: border.copyWith(
        borderSide: BorderSide(color: _fieldError, width: 1.5),
      ),
      suffixIconConstraints: const BoxConstraints(minWidth: 54, minHeight: 38),
      suffixIcon: secretKey == null
          ? null
          : AFIconButton(
              tooltip: hidden
                  ? text('显示凭证', 'Show credential')
                  : text('隐藏凭证', 'Hide credential'),
              constraints: const BoxConstraints(minWidth: 54, minHeight: 38),
              padding: EdgeInsets.zero,
              iconSize: 20,
              color: _muted,
              onPressed: _busy
                  ? null
                  : () => _updateWorkspace(() {
                        if (hidden) {
                          _visibleCredentials.add(secretKey);
                        } else {
                          _visibleCredentials.remove(secretKey);
                        }
                      }),
              icon: Icon(
                hidden
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
              ),
            ),
    );
  }

  Future<void> _openWorkspaceGuide() async {
    var opened = false;
    try {
      opened = await launchUrl(
        widget.workspaceGuide!,
        mode: LaunchMode.externalApplication,
      );
    } on Exception {
      // A desktop without a registered browser reports a platform error.
    }
    if (!opened && mounted) {
      _updateWorkspace(() {
        _notice = null;
        _error = text('无法打开文档。', 'Could not open the guide.');
      });
    }
  }

  Widget _workspaceSectionTitle(String label) => Semantics(
        header: true,
        child: Text(label, style: _typeStyle(15, strong: true)),
      );

  List<Widget> _workspaceBody() => switch (_workspaceStep) {
        _WorkspaceSyncStep.credentials => [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 6,
              children: [
                _workspaceSectionTitle(text('选择类型', 'Source type')),
                if (widget.workspaceGuide != null)
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        text('在以下地址获取凭证：', 'Get your credentials: '),
                        style: _typeStyle(12, color: _muted),
                      ),
                      TextButton(
                        onPressed: _busy ? null : _openWorkspaceGuide,
                        style: TextButton.styleFrom(
                          foregroundColor: _accent,
                          minimumSize: const Size(0, 24),
                          padding: EdgeInsets.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          textStyle: _typeStyle(12, strong: true),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(text('打开文档', 'Open guide')),
                            const SizedBox(width: 4),
                            Transform.rotate(
                              angle: -0.7,
                              child: const Icon(Icons.link, size: 16),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
              ],
            ),
            SizedBox(height: _compact ? 16 : 24),
            _field(
              _name,
              'name',
              text('名称', 'Name'),
              hint: text('请输入数据源名称', 'Enter a data source name'),
              readOnly: _source != null,
              required: true,
            ),
            SizedBox(height: _compact ? 4 : 10),
            Divider(height: 1, color: _line),
            SizedBox(height: _compact ? 16 : 25),
            _workspaceSectionTitle(text('凭证', 'Credentials')),
            SizedBox(height: _compact ? 12 : 26),
            if (_workspaceNeedsCredentials)
              _credentialForm()
            else ...[
              for (final field in _fields)
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: _workspaceField(
                    _credentialLabel(field),
                    required: false,
                    input: InputDecorator(
                      decoration: _workspaceDecoration('', null),
                      child: Text(
                        _type == 'gitlab' && field['key'] == 'base_url'
                            ? _credentials['base_url']!.text
                            : '********',
                      ),
                    ),
                  ),
                ),
            ],
          ],
        _WorkspaceSyncStep.scope => [
            _workspaceSectionTitle(text('同步范围', 'Sync scope')),
            const SizedBox(height: 12),
            if (_source == null)
              ..._gitlabScopeFields()
            else
              ..._gitlabScopeSummary(),
          ],
        _WorkspaceSyncStep.policy => _workspacePolicy(),
      };

  Future<void> _workspaceNext() async {
    switch (_workspaceStep) {
      case _WorkspaceSyncStep.credentials:
        if (!_form.currentState!.validate()) return;
        if (_source != null && _workspaceNeedsCredentials) {
          await _saveCredentials(
            onSaved: () {
              _clearResources();
              if (!_editing) _ids.clear();
              _go(_WorkspaceSyncStep.scope);
            },
          );
        } else if (_source == null && _type != 'gitlab') {
          await _create(onSaved: () => _go(_WorkspaceSyncStep.scope));
        } else {
          _updateWorkspace(() => _go(_WorkspaceSyncStep.scope));
        }
        if (mounted &&
            (!_editing || _explicitPages) &&
            _pickingScope &&
            !_loaded.contains('')) {
          await _loadResources();
        }
      case _WorkspaceSyncStep.scope:
        if (_type == 'gitlab' && _source == null) {
          if (!_form.currentState!.validate()) return;
        } else if (_type != 'gitlab' && _ids.isEmpty) {
          _updateWorkspace(() {
            _error = text('请至少选择一个同步资源。', 'Select at least one resource.');
          });
          return;
        }
        _updateWorkspace(() => _go(_WorkspaceSyncStep.policy));
      case _WorkspaceSyncStep.policy:
        if (_source == null) {
          // The initial GitLab connection also needs the project chosen in step 3.
          final policy = (_intervalMinutes, _mode, _conflict, _deletions);
          await _create();
          if (!mounted || _source == null) return;
          _intervalMinutes = policy.$1;
          _mode = policy.$2;
          _conflict = policy.$3;
          _deletions = policy.$4;
        }
        await _save(onSaved: widget.onBack, syncNow: !_editing);
    }
  }

  Widget _workspaceFooter() {
    final step = _workspaceStep;
    final editingCredentials =
        _editing && step == _WorkspaceSyncStep.credentials;
    final test = step == _WorkspaceSyncStep.credentials
        ? _workspaceTestConnection()
        : null;
    final back = step == _WorkspaceSyncStep.policy ||
            (!_editing && step == _WorkspaceSyncStep.scope)
        ? _workspaceButton(
            text('上一步', 'Back'),
            () => _updateWorkspace(
              () => _go(_WorkspaceSyncStep.values[step.index - 1]),
            ),
            width: 69,
          )
        : null;
    final actions = [
      if (step == _WorkspaceSyncStep.credentials && !_workspaceNeedsCredentials)
        _workspaceButton(
          text('更新凭据', 'Replace credentials'),
          () => _updateWorkspace(() {
            _replaceCredentials = true;
            _resetWorkspaceTest();
          }),
          width: 85,
        )
      else
        _workspaceButton(
          editingCredentials
              ? text('返回范围', 'Back to scope')
              : _editing
                  ? text('返回数据源', 'Back to data sources')
                  : text('取消', 'Cancel'),
          editingCredentials
              ? () => _openWorkspaceEditStep(_WorkspaceSyncStep.scope)
              : widget.onBack,
          width: 85,
        ),
      _workspaceButton(
        editingCredentials
            ? _workspaceNeedsCredentials
                ? text('保存新凭据', 'Save new credentials')
                : text('返回范围', 'Back to scope')
            : step == _WorkspaceSyncStep.policy
                ? _editing
                    ? text('保存', 'Save')
                    : text('创建并立即同步', 'Create and sync now')
                : text('下一步', 'Next'),
        _workspaceNext,
        primary: true,
        width: 135,
      ),
    ];
    final end = Wrap(
      alignment: WrapAlignment.end,
      spacing: 16,
      runSpacing: 8,
      children: actions,
    );
    if (test == null && back == null) return end;
    final start = Wrap(
      spacing: 8,
      runSpacing: 6,
      children: [if (back != null) back, if (test != null) test],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        return constraints.maxWidth >= 520 ||
                (test == null && constraints.maxWidth >= 340)
            ? Row(
                children: [
                  start,
                  const SizedBox(width: 16),
                  Expanded(child: end),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  start,
                  const SizedBox(height: 8),
                  end,
                ],
              );
      },
    );
  }

  Widget _workspaceTestConnection() {
    final passed = _workspaceConnectionPassed;
    final failed = passed == false;
    final tint = failed
        ? _fieldError
        : _dark
            ? const Color(0xFFA1DABD)
            : const Color(0xFF286249);
    final mark = _dark
        ? tint
        : failed
            ? const Color(0xFFE5484D)
            : const Color(0xFF459D73);
    return Wrap(
      spacing: 12,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _workspaceButton(
          text('测试连接', 'Test connection'),
          _test,
          width: 107,
          leading: passed == null
              ? null
              : Icon(
                  failed ? Icons.error_outline : Icons.check_circle,
                  size: 16,
                  color: mark,
                ),
        ),
        if (passed != null)
          Semantics(
            liveRegion: true,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                color: (failed ? mark : tint)
                    .withValues(alpha: _dark ? 0.15 : 0.17),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.circle, size: 6, color: mark),
                    const SizedBox(width: 4),
                    Text(
                      failed
                          ? text('连接失败', 'Connection failed')
                          : text('已连接', 'Connected'),
                      style: _typeStyle(12, color: tint, strong: true),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _workspaceButton(
    String label,
    VoidCallback onPressed, {
    bool primary = false,
    double width = 0,
    Widget? leading,
  }) {
    final style = OutlinedButton.styleFrom(
      foregroundColor: primary ? Colors.white : _ink,
      disabledForegroundColor: _ink.withValues(alpha: 0.38),
      backgroundColor: primary ? _orange : Colors.transparent,
      disabledBackgroundColor: primary ? _orange.withValues(alpha: 0.2) : null,
      side: BorderSide(
        color: primary ? Colors.transparent : _ink.withValues(alpha: 0.24),
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      minimumSize: Size(width, 33),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      textStyle: _typeStyle(14, strong: true),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.standard,
    );
    return OutlinedButton(
      onPressed: _busy ? null : onPressed,
      style: style,
      child: leading == null
          ? Text(label)
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [leading, const SizedBox(width: 8), Text(label)],
            ),
    );
  }
}

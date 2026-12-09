import 'package:appflowy/features/workspace/logic/workspace_bloc.dart';
import 'package:appflowy/plugins/database/calendar/application/calendar_unsaved_guard.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_actions.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_add_menu.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_cubit.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_plugin.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_service.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_style.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_web_import_dialog.dart';
import 'package:appflowy/startup/plugin/plugin.dart';
import 'package:appflowy/workspace/application/tabs/tabs_bloc.dart';
import 'package:appflowy/workspace/presentation/home/home_sizes.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/shared/sidebar_entry_style.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flowy_infra_ui/widget/mouse_hover_builder.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:uuid/uuid.dart';

class SidebarKnowledgeBaseButton extends StatefulWidget {
  const SidebarKnowledgeBaseButton({super.key});

  @override
  State<SidebarKnowledgeBaseButton> createState() =>
      _SidebarKnowledgeBaseButtonState();
}

class _SidebarKnowledgeBaseButtonState
    extends State<SidebarKnowledgeBaseButton> {
  static const _entryInset = 9.0;
  static const _entryIconSize = 16.0;
  static const _entryIconGap = 4.0;

  bool? _expanded;
  final _expandedCategories = {KnowledgeBaseCategory.private};
  (KnowledgeBaseCategory, String)? _openMenu;

  KnowledgeBaseCubit get _cubit => context.read<KnowledgeBaseCubit>();

  void _open(Object? target, {bool dataSources = false}) =>
      CalendarUnsavedGuard.instance.maybeConfirmLeave(context, () {
        if (!mounted ||
            (target is KnowledgeBase &&
                target.workspaceId !=
                    context
                        .read<UserWorkspaceBloc>()
                        .state
                        .currentWorkspace
                        ?.workspaceId)) {
          return;
        }
        _cubit.dataSourceBaseId.value =
            dataSources && target is KnowledgeBase ? target.id : null;
        context.read<TabsBloc>().add(
              TabsEvent.openPlugin(
                plugin: makePlugin(
                  pluginType: PluginType.knowledgeBase,
                  data: target,
                ),
              ),
            );
      });

  Future<void> _create(KnowledgeBaseCategory category) async {
    final workspace = context.read<UserWorkspaceBloc>().state.currentWorkspace;
    if (workspace == null) return;
    final cubit = _cubit;
    final base = await showDialog<KnowledgeBase>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _CreateKnowledgeBaseDialog(
        service: cubit.service,
        workspaceId: workspace.workspaceId,
        category: category,
      ),
    );
    if (base == null || !mounted || cubit.isClosed) return;
    setState(() => _expandedCategories.add(category));
    await cubit.load();
    if (mounted) _open(base);
  }

  Future<void> _importWebPage(KnowledgeBase base) async {
    final cubit = _cubit;
    final imported = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => KnowledgeBaseWebImportDialog(
        base: base,
        service: cubit.service,
      ),
    );
    if (imported != true || !mounted || cubit.isClosed) return;
    cubit.refreshDocuments(base.id);
    _open(base);
  }

  Future<void> _addContent(
    KnowledgeBase base,
    KnowledgeBaseAddition addition,
  ) async {
    final cubit = _cubit;
    final changed =
        await showKnowledgeBaseAddition(context, base, cubit.service, addition);
    if (changed != true || !mounted || cubit.isClosed) return;
    cubit.refreshDocuments(base.id);
    _open(base);
  }

  @override
  Widget build(BuildContext context) {
    final appearance = KnowledgeBaseStyle.of(context);
    final activePlugin = context.select((TabsBloc bloc) {
      final plugin = bloc.state.currentPageManager.plugin;
      return plugin is KnowledgeBasePlugin ? plugin : null;
    });
    final expanded = _expanded ?? (activePlugin != null);
    final activeBaseId = activePlugin?.base?.id ??
        (activePlugin != null && activePlugin.category == null
            ? context.select(
                (UserWorkspaceBloc? bloc) =>
                    bloc?.state.currentWorkspace?.workspaceId,
              )
            : null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionHeader(
          label: kbText(context, '知识库', 'Knowledge bases'),
          expanded: expanded,
          style: appearance.label.copyWith(
            color: sidebarTextStyle(context).color,
          ),
          onTap: () {
            setState(() => _expanded = !expanded);
            if (expanded) return;
            _cubit.ensureLoaded();
            if (activePlugin == null) _open(null);
          },
        ),
        if (expanded)
          BlocBuilder<KnowledgeBaseCubit, AsyncSnapshot<List<KnowledgeBase>>>(
            builder: (context, state) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final category in KnowledgeBaseCategory.values)
                  _category(category, state, activeBaseId),
              ],
            ),
          ),
      ],
    );
  }

  Widget _sectionHeader({
    Key? key,
    required String label,
    required bool expanded,
    required TextStyle style,
    required VoidCallback onTap,
    double? height,
  }) {
    final theme = AppFlowyTheme.of(context);
    final appearance = KnowledgeBaseStyle.of(context);
    final verticalPadding = height == null ? 7.0 : 0.0;
    final header = Semantics(
      expanded: expanded,
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: AFGhostIconTextButton.primary(
          key: key,
          text: label,
          textStyle: style,
          mainAxisAlignment: MainAxisAlignment.start,
          padding: EdgeInsetsDirectional.fromSTEB(
            height == null
                ? sidebarEntryPaddingNoIcon.left + theme.spacing.m
                : 13,
            verticalPadding,
            6,
            verticalPadding,
          ),
          iconTextGap: 0,
          borderRadius: theme.borderRadius.s,
          showExpandArrow: true,
          isExpanded: expanded,
          iconBuilder: (_, __, ___) => const SizedBox.shrink(),
          expandArrowBuilder: (_, __, ___) => Icon(
            expanded ? Icons.keyboard_arrow_down : Icons.chevron_right,
            size: 14,
            color: appearance.muted,
          ),
          onTap: onTap,
        ),
      ),
    );
    return SizedBox(height: height, child: header);
  }

  Widget _category(
    KnowledgeBaseCategory category,
    AsyncSnapshot<List<KnowledgeBase>> state,
    String? activeBaseId,
  ) {
    final appearance = KnowledgeBaseStyle.of(context);
    final expanded = _expandedCategories.contains(category);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MouseHoverBuilder(
          builder: (context, isHovered) => Row(
            children: [
              Expanded(
                child: _sectionHeader(
                  key: ValueKey('knowledge-base-category-${category.name}'),
                  label: category.label(context),
                  style: sidebarEntryTextStyle(context).copyWith(
                    color: appearance.primary,
                  ),
                  height: HomeSpaceViewSizes.viewHeight,
                  expanded: expanded,
                  onTap: () {
                    setState(() {
                      if (expanded) {
                        _expandedCategories.remove(category);
                      } else {
                        _expandedCategories.add(category);
                      }
                    });
                    _open(category);
                  },
                ),
              ),
              if (isHovered && category != KnowledgeBaseCategory.favorites)
                IconButton(
                  key: ValueKey('knowledge-base-create-${category.name}'),
                  tooltip: kbText(
                    context,
                    '创建${category.label(context)}',
                    'Create ${category == KnowledgeBaseCategory.private ? 'private' : 'shared'} knowledge base',
                  ),
                  constraints: const BoxConstraints.tightFor(
                    width: 28,
                    height: 28,
                  ),
                  style: IconButton.styleFrom(
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  padding: EdgeInsets.zero,
                  icon: Icon(Icons.add, size: 16, color: appearance.muted),
                  onPressed: () => _create(category),
                )
              else if (category != KnowledgeBaseCategory.favorites)
                const SizedBox(width: 28),
            ],
          ),
        ),
        if (expanded)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 2),
            child: _bases(category, state, activeBaseId),
          ),
      ],
    );
  }

  Widget _bases(
    KnowledgeBaseCategory category,
    AsyncSnapshot<List<KnowledgeBase>> state,
    String? activeBaseId,
  ) {
    if (state.connectionState == ConnectionState.waiting) {
      return const Padding(
        padding: EdgeInsets.all(8),
        child: Align(
          alignment: Alignment.centerLeft,
          child: SizedBox.square(
            dimension: 14,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    if (state.hasError) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(kbError(context, state.error)),
          TextButton(
            onPressed: () => _cubit.load(),
            child: Text(kbText(context, '重试', 'Retry')),
          ),
        ],
      );
    }
    final bases = (state.data ?? []).where(category.includes).toList();
    if (bases.isEmpty) {
      return Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(
          _entryInset + _entryIconSize + _entryIconGap,
          6,
          8,
          6,
        ),
        child: Text(
          kbText(context, '暂无知识库', 'No knowledge bases'),
          style: KnowledgeBaseStyle.of(context).label,
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final base in bases)
          _baseRow(category, base, selected: base.id == activeBaseId),
      ],
    );
  }

  Widget _baseRow(
    KnowledgeBaseCategory category,
    KnowledgeBase base, {
    required bool selected,
  }) {
    final theme = AppFlowyTheme.of(context);
    final appearance = KnowledgeBaseStyle.of(context);
    final sidebarStyle = sidebarViewItemStyle(context);
    final style = sidebarEntryTextStyle(context).copyWith(
      color:
          selected && appearance.isDark ? sidebarStyle.selectedTextColor : null,
    );
    final id = (category, base.id);
    return MouseHoverBuilder(
      key: ValueKey(id),
      builder: (context, isHovered) {
        final showActions = selected || isHovered || _openMenu == id;
        void menuChanged(bool open) =>
            setState(() => _openMenu = open ? id : null);

        return DecoratedBox(
          decoration: BoxDecoration(
            color: selected
                ? sidebarStyle.selectedBackgroundColor
                : isHovered
                    ? sidebarStyle.hoverColor
                    : null,
            borderRadius: BorderRadius.circular(theme.borderRadius.s),
          ),
          child: Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: HomeSpaceViewSizes.viewHeight,
                  child: Semantics(
                    selected: selected,
                    child: Tooltip(
                      message: base.name,
                      child: AFGhostIconTextButton(
                        key: ValueKey(
                          'knowledge-base-${category.name}-${base.id}',
                        ),
                        text: base.name,
                        mainAxisAlignment: MainAxisAlignment.start,
                        padding: const EdgeInsetsDirectional.only(
                          start: _entryInset,
                          end: 4,
                        ),
                        textStyle: style,
                        borderRadius: theme.borderRadius.s,
                        iconTextGap: _entryIconGap,
                        iconBuilder: (_, __, ___) => KnowledgeBaseIcon(
                          base: base,
                          fallback: Icons.auto_stories_outlined,
                          size: _entryIconSize,
                          color: style.color,
                        ),
                        onTap: () => _open(base),
                      ),
                    ),
                  ),
                ),
              ),
              if (showActions) ...[
                SizedBox.square(
                  dimension: 26,
                  child: KnowledgeBaseActions(
                    key: ValueKey(
                      'knowledge-base-more-${category.name}-${base.id}',
                    ),
                    base: base,
                    iconColor: appearance.muted,
                    onOpenChanged: menuChanged,
                    onDuplicated: (copy) {
                      if (!mounted) return;
                      setState(() {
                        _expandedCategories.add(KnowledgeBaseCategory.private);
                      });
                      _open(copy);
                    },
                  ),
                ),
                SizedBox.square(
                  dimension: 28,
                  child: KnowledgeBaseAddMenu(
                    key: ValueKey(
                      'knowledge-base-add-${category.name}-${base.id}',
                    ),
                    canManage: base.canManage,
                    canAddContent: base.canWrite && base.ready,
                    onAddContent: (addition) => _addContent(base, addition),
                    iconColor: appearance.muted,
                    onOpenChanged: menuChanged,
                    onImportWebPage: () => _importWebPage(base),
                    onLinkDataSource: () => _open(base, dataSources: true),
                  ),
                ),
              ] else
                const SizedBox(width: 54),
            ],
          ),
        );
      },
    );
  }
}

class _CreateKnowledgeBaseDialog extends StatefulWidget {
  const _CreateKnowledgeBaseDialog({
    required this.service,
    required this.workspaceId,
    required this.category,
  });

  final KnowledgeBaseService service;
  final String workspaceId;
  final KnowledgeBaseCategory category;

  @override
  State<_CreateKnowledgeBaseDialog> createState() =>
      _CreateKnowledgeBaseDialogState();
}

class _CreateKnowledgeBaseDialogState
    extends State<_CreateKnowledgeBaseDialog> {
  final _name = TextEditingController();
  String _type = 'document';
  String? _requestId;
  String? _requestName;
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final name = _name.text.trim();
    if (_saving || name.isEmpty) return;
    if (_requestId == null || _requestName != name) {
      _requestName = name;
      _requestId = const Uuid().v4();
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final data = await widget.service.post('create', {
        'workspace_id': widget.workspaceId,
        'name': name,
        'type': _type,
        'visibility': widget.category.name,
        'request_id': _requestId,
      });
      final base = KnowledgeBase.fromJson(data['base'] as Map<String, dynamic>);
      if (mounted) Navigator.of(context).pop(base);
    } catch (error) {
      if (mounted) setState(() => _error = kbError(context, error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_saving,
        child: AlertDialog(
          scrollable: true,
          title: Text(
            kbText(
              context,
              '创建${widget.category.label(context)}',
              'Create ${widget.category == KnowledgeBaseCategory.private ? 'private' : 'shared'} knowledge base',
            ),
          ),
          content: SizedBox(
            width: 320,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: _name,
                  autofocus: true,
                  enabled: !_saving,
                  maxLength: 100,
                  decoration: InputDecoration(
                    labelText: kbText(context, '知识库名称', 'Knowledge base name'),
                    border: const OutlineInputBorder(),
                  ),
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _submit(),
                ),
                const SizedBox(height: 12),
                Text(kbText(context, '知识库类型', 'Knowledge base type')),
                const SizedBox(height: 6),
                SegmentedButton<String>(
                  segments: [
                    ButtonSegment(
                        value: 'document',
                        label: Text(kbText(context, '文档', 'Document'))),
                    ButtonSegment(
                        value: 'faq',
                        label: Text(kbText(context, '问答', 'FAQ'))),
                  ],
                  selected: {_type},
                  onSelectionChanged: _saving
                      ? null
                      : (values) => setState(() {
                            _type = values.single;
                            _requestId = null;
                            _error = null;
                          }),
                ),
                const SizedBox(height: 6),
                Text(kbText(context, '创建后无法更改知识库类型。',
                    'The type cannot be changed after creation.')),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _error!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: _saving ? null : () => Navigator.of(context).pop(),
              child: Text(kbText(context, '取消', 'Cancel')),
            ),
            FilledButton(
              onPressed: _saving || _name.text.trim().isEmpty ? null : _submit,
              child: Text(
                _saving
                    ? kbText(context, '创建中…', 'Creating…')
                    : kbText(context, '创建', 'Create'),
              ),
            ),
          ],
        ),
      );
}

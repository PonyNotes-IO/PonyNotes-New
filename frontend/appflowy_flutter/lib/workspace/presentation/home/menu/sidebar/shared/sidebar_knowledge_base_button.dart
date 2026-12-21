import 'package:appflowy/features/workspace/logic/workspace_feature_roles.dart';
import 'package:appflowy/features/workspace/logic/workspace_bloc.dart';
import 'package:appflowy/plugins/database/calendar/application/calendar_unsaved_guard.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_actions.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_add_menu.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_create_dialog.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_cubit.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_faq.dart';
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
  bool _canUseShared = false;
  final _expandedCategories = {KnowledgeBaseCategory.private};
  (KnowledgeBaseCategory, String)? _openMenu;

  KnowledgeBaseCubit get _cubit => context.read<KnowledgeBaseCubit>();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _canUseShared =
        WorkspaceAccess.maybeOf(context)?.knowledge != FeatureRole.none;
    if (!_canUseShared) _expanded ??= true;
    if (_expanded == true) {
      context.read<KnowledgeBaseCubit?>()?.ensureLoaded();
    }
  }

  void _open(Object? target,
          {bool dataSources = false, bool newDocument = false}) =>
      CalendarUnsavedGuard.instance.maybeConfirmLeave(context, () {
        if (!mounted ||
            (!_canUseShared &&
                (target == KnowledgeBaseCategory.shared ||
                    (target is KnowledgeBase &&
                        target.visibility != 'private'))) ||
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
        _cubit.newDocumentBaseId.value =
            newDocument && target is KnowledgeBase ? target.id : null;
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
      barrierColor: AppFlowyTheme.of(context).surfaceColorScheme.overlay,
      barrierDismissible: false,
      builder: (_) => KnowledgeBaseCreateDialog(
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
    if (addition == KnowledgeBaseAddition.editor) {
      _open(base, newDocument: true);
      return;
    }
    final cubit = _cubit;
    final changed =
        await showKnowledgeBaseAddition(context, base, cubit.service, addition);
    if (changed != true || !mounted || cubit.isClosed) return;
    cubit.refreshDocuments(base.id);
    _open(base);
  }

  @override
  Widget build(BuildContext context) {
    final activePlugin = context.select((TabsBloc? bloc) {
      final plugin = bloc?.state.currentPageManager.plugin;
      return plugin is KnowledgeBasePlugin ? plugin : null;
    });
    final expanded = _expanded ?? (!_canUseShared || activePlugin != null);
    final hasCatalog = context.read<KnowledgeBaseCubit?>() != null;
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
          style: sidebarTextStyle(context),
          onTap: () {
            setState(() => _expanded = !expanded);
            if (expanded || !hasCatalog) return;
            _cubit.ensureLoaded();
            if (activePlugin == null) {
              _open(_canUseShared ? null : KnowledgeBaseCategory.private);
            }
          },
        ),
        if (expanded && !hasCatalog) ...[
          _category(KnowledgeBaseCategory.private),
          _category(KnowledgeBaseCategory.shared),
        ] else if (expanded)
          BlocBuilder<KnowledgeBaseCubit, AsyncSnapshot<List<KnowledgeBase>>>(
            builder: (context, state) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final category in KnowledgeBaseCategory.values)
                  _category(
                    category,
                    state: category == KnowledgeBaseCategory.shared &&
                            !_canUseShared
                        ? null
                        : state,
                    activeBaseId: activeBaseId,
                  ),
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
    Color? arrowColor,
    double? height,
  }) {
    final theme = AppFlowyTheme.of(context);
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
            color: arrowColor ?? theme.textColorScheme.secondary,
          ),
          onTap: onTap,
        ),
      ),
    );
    return SizedBox(height: height, child: header);
  }

  Widget _category(
    KnowledgeBaseCategory category, {
    AsyncSnapshot<List<KnowledgeBase>>? state,
    String? activeBaseId,
  }) {
    final appearance = KnowledgeBaseStyle.of(context);
    final iconColor =
        appearance.isDark ? IconTheme.of(context).color : appearance.muted;
    final expanded = _expandedCategories.contains(category);
    final label = category == KnowledgeBaseCategory.shared
        ? kbText(context, '协作知识库', 'Shared knowledge bases')
        : category.label(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MouseHoverBuilder(
          builder: (context, isHovered) => Row(
            children: [
              Expanded(
                child: _sectionHeader(
                  key: ValueKey('knowledge-base-category-${category.name}'),
                  label: label,
                  style: sidebarEntryTextStyle(context).copyWith(
                    color: appearance.isDark ? null : appearance.primary,
                  ),
                  arrowColor: iconColor,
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
                    if (state != null) _open(category);
                  },
                ),
              ),
              if (isHovered &&
                  state != null &&
                  (category == KnowledgeBaseCategory.private ||
                      (category == KnowledgeBaseCategory.shared &&
                          (WorkspaceAccess.maybeOf(context)
                                  ?.knowledge
                                  .canManage ??
                              false))))
                IconButton(
                  key: ValueKey('knowledge-base-create-${category.name}'),
                  tooltip: kbText(
                    context,
                    '创建$label',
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
                  icon: Icon(Icons.add, size: 16, color: iconColor),
                  onPressed: () => _create(category),
                )
              else if (category != KnowledgeBaseCategory.favorites)
                const SizedBox(width: 28),
            ],
          ),
        ),
        if (expanded && state != null)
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
    final bases = (state.data ?? [])
        .where(
          (base) =>
              (_canUseShared || base.visibility == 'private') &&
              category.includes(base),
        )
        .toList();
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
                if (base.canWrite)
                  SizedBox.square(
                    dimension: 28,
                    child: base.isFaq
                        ? knowledgeBaseFaqAddMenu(
                            this.context,
                            base,
                            key: ValueKey(
                              'knowledge-base-add-${category.name}-${base.id}',
                            ),
                            compact: true,
                            onOpenChanged: menuChanged,
                            onChanged: (_) {
                              if (!selected) _open(base);
                            },
                          )
                        : KnowledgeBaseAddMenu(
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
                SizedBox(width: base.canWrite ? 54 : 26),
            ],
          ),
        );
      },
    );
  }
}

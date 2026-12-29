import 'package:appflowy/features/workspace/logic/workspace_feature_roles.dart';
import 'package:appflowy/features/workspace/logic/workspace_bloc.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_actions.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_cubit.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_contents.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_faq.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_service.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_style.dart';
import 'package:appflowy/shared/af_icon_button.dart';
import 'package:appflowy/workspace/presentation/home/home_stack.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

class KnowledgeBasePage extends StatelessWidget {
  const KnowledgeBasePage({
    super.key,
    required this.category,
    this.baseId,
  });
  final KnowledgeBaseCategory? category;
  final String? baseId;

  @override
  Widget build(BuildContext context) {
    final role = WorkspaceAccess.maybeOf(context)?.knowledge;
    final privateOnly = role == FeatureRole.none;
    if (privateOnly && category == KnowledgeBaseCategory.shared) {
      return const Center(child: Text('当前没有协作知识库访问权限'));
    }
    final identity = context.select(
      (UserWorkspaceBloc bloc) => (
        bloc.state.userProfile.id.toString(),
        bloc.state.currentWorkspace?.workspaceId,
      ),
    );
    return KnowledgeBaseView(
      key: ValueKey((identity, category, baseId, role)),
      privateOnly: privateOnly,
      category: category ??
          (privateOnly
              ? KnowledgeBaseCategory.private
              : KnowledgeBaseCategory.shared),
      currentBaseId:
          baseId ?? (category == null && !privateOnly ? identity.$2 : null),
    );
  }
}

class KnowledgeBaseView extends StatefulWidget {
  const KnowledgeBaseView({
    super.key,
    required this.category,
    this.currentBaseId,
    this.privateOnly = false,
  });
  final KnowledgeBaseCategory category;
  final String? currentBaseId;
  final bool privateOnly;

  @override
  State<KnowledgeBaseView> createState() => _KnowledgeBaseViewState();
}

class _KnowledgeBaseViewState extends State<KnowledgeBaseView> {
  late KnowledgeBaseCategory _category = widget.category;
  String _query = '';
  KnowledgeBase? _selected;

  KnowledgeBaseCubit get _cubit => context.read<KnowledgeBaseCubit>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_cubit.state.connectionState == ConnectionState.none) {
        _cubit.ensureLoaded();
      } else {
        _onBases(_cubit.state);
      }
    });
  }

  bool _visible(KnowledgeBase base) =>
      !widget.privateOnly || base.visibility == 'private';

  void _onBases(AsyncSnapshot<List<KnowledgeBase>> state) {
    if (!state.hasData) {
      if (_selected != null) setState(() => _selected = null);
      return;
    }
    final bases = state.data!.where(_visible);
    final selected =
        bases.where((base) => base.id == _selected?.id).firstOrNull;
    final initial =
        bases.where((base) => base.id == widget.currentBaseId).firstOrNull;
    setState(() {
      _selected = selected ?? (_selected != null ? null : initial);
    });
  }

  void _open(KnowledgeBase base) => setState(() => _selected = base);

  @override
  Widget build(BuildContext context) =>
      BlocListener<KnowledgeBaseCubit, AsyncSnapshot<List<KnowledgeBase>>>(
        listener: (_, state) => _onBases(state),
        child: _selected != null
            ? _selected!.isFaq
                ? KnowledgeBaseFaq(
                    key: ValueKey(_selected!.id),
                    base: _selected!,
                  )
                : KnowledgeBaseContents(
                    key: ValueKey(_selected!.id),
                    base: _selected!,
                  )
            : Material(
                color: homeContentBackgroundColor(context),
                child: Row(
                  children: [
                    SizedBox(
                      key: const ValueKey('knowledge-base-middle-pane'),
                      width: knowledgeBaseMiddlePaneWidth,
                      child: Material(
                        color: homeContentBackgroundColor(context),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(10, 8, 10, 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    Icons.menu_book_outlined,
                                    size: 18,
                                    color: KnowledgeBaseStyle.of(context)
                                        .secondary,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      kbText(context, '知识库', 'Knowledge bases'),
                                      style:
                                          KnowledgeBaseStyle.of(context).title,
                                    ),
                                  ),
                                  AFPopupMenuButton<KnowledgeBaseCategory>(
                                    position: PopupMenuPosition.under,
                                    tooltip: kbText(
                                      context,
                                      '知识库分类',
                                      'Knowledge base category',
                                    ),
                                    icon:
                                        const Icon(Icons.filter_list, size: 18),
                                    onSelected: (category) =>
                                        setState(() => _category = category),
                                    itemBuilder: (_) => [
                                      for (final category
                                          in KnowledgeBaseCategory.values)
                                        if (!widget.privateOnly ||
                                            category !=
                                                KnowledgeBaseCategory.shared)
                                          PopupMenuItem(
                                            value: category,
                                            child: Text(
                                              '${category.label(context)}  ${(_cubit.state.data ?? []).where(_visible).where(category.includes).length}',
                                            ),
                                          ),
                                    ],
                                  ),
                                  AFIconButton(
                                    visualDensity: VisualDensity.compact,
                                    tooltip: kbText(context, '刷新', 'Refresh'),
                                    onPressed: () => _cubit.load(),
                                    icon: const Icon(Icons.refresh, size: 18),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Expanded(
                                child: BlocBuilder<KnowledgeBaseCubit,
                                    AsyncSnapshot<List<KnowledgeBase>>>(
                                  builder: (context, state) => _bases(state),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    VerticalDivider(
                      width: 1,
                      thickness: 1,
                      color: KnowledgeBaseStyle.of(context).border,
                    ),
                    Expanded(
                      child: _message(
                        kbText(
                          context,
                          '选择知识库以浏览其中的文件。',
                          'Select a knowledge base to browse its files.',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
      );

  Widget _bases(AsyncSnapshot<List<KnowledgeBase>> state) {
    final bases = state.data ?? [];
    final filtered = bases
        .where(
          (base) =>
              _visible(base) &&
              _category.includes(base) &&
              base.name.toLowerCase().contains(_query.toLowerCase()),
        )
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        KnowledgeBaseSearchField(
          initialQuery: _query,
          onChanged: (value) => setState(() => _query = value.trim()),
          hint: kbText(context, '搜索知识库名称', 'Search library names'),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: state.connectionState == ConnectionState.waiting
              ? const Center(child: CircularProgressIndicator())
              : state.hasError
                  ? _message(
                      kbError(context, state.error),
                      retry: () => _cubit.load(),
                    )
                  : filtered.isEmpty
                      ? _message(_emptyMessage())
                      : ListView.separated(
                          itemCount: filtered.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(height: 4),
                          itemBuilder: (_, index) => _baseRow(filtered[index]),
                        ),
        ),
      ],
    );
  }

  String _emptyMessage() {
    if (_query.isNotEmpty) {
      return kbText(context, '没有匹配的知识库。', 'No matching knowledge bases.');
    }
    return switch (_category) {
      KnowledgeBaseCategory.private => kbText(
          context,
          '暂无私有知识库。可在你拥有的知识库菜单中设为私有。',
          'No private knowledge bases. Set a knowledge base you own to private from its menu.',
        ),
      KnowledgeBaseCategory.shared => kbText(
          context,
          '暂无共享知识库。工作空间的知识库设为共享后会显示在这里。',
          'No shared knowledge bases. Shared workspace knowledge bases appear here.',
        ),
      KnowledgeBaseCategory.favorites => kbText(
          context,
          '暂无最爱知识库。点击知识库旁的星标即可收藏。',
          'No favorites yet. Select the star beside a knowledge base to add one.',
        ),
    };
  }

  Widget _baseRow(KnowledgeBase base) {
    final private = base.visibility == 'private';
    final theme = AppFlowyTheme.of(context);
    final style = KnowledgeBaseStyle.of(context);
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      hoverColor: theme.fillColorScheme.contentHover,
      minLeadingWidth: 0,
      horizontalTitleGap: 8,
      leading: KnowledgeBaseIcon(
        base: base,
        fallback: private ? Icons.lock_outline : Icons.people_outline,
        size: 17,
        color: style.secondary,
      ),
      title: Text(
        base.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style.body,
      ),
      subtitle: Text(
        [
          kbText(context, '工作空间知识库', 'Workspace knowledge base'),
          private
              ? kbText(context, '仅所有者可见', 'Owner only')
              : kbText(context, '空间成员可见', 'Workspace members'),
          if (!base.ready) kbText(context, '等待同步', 'Awaiting sync'),
        ].join(' · '),
        style: style.caption.copyWith(color: style.sectionText),
      ),
      onTap: () => _open(base),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AFIconButton(
            constraints: const BoxConstraints.tightFor(width: 30, height: 32),
            padding: EdgeInsets.zero,
            iconSize: 18,
            tooltip: base.isFavorite
                ? kbText(context, '取消最爱', 'Remove favorite')
                : kbText(context, '加入最爱', 'Add favorite'),
            icon: Icon(
              base.isFavorite ? Icons.star : Icons.star_border,
              color: base.isFavorite ? const Color(0xFFD99A23) : null,
            ),
            onPressed: () => _cubit.load(
              action: 'favorite',
              payload: {
                ...base.target,
                'is_favorite': !base.isFavorite,
              },
            ),
          ),
          if (base.canChangeVisibility)
            AFPopupMenuButton<String>(
              constraints: const BoxConstraints(minWidth: 200),
              padding: EdgeInsets.zero,
              iconSize: 18,
              tooltip: kbText(context, '知识库权限', 'Knowledge base access'),
              icon: const Icon(Icons.more_horiz, size: 20),
              onSelected: (value) => _cubit.load(
                action: 'visibility',
                payload: {
                  ...base.target,
                  'visibility': value,
                },
              ),
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: private ? 'shared' : 'private',
                  child: Text(
                    private
                        ? kbText(
                            context,
                            '设为共享（空间成员可见）',
                            'Share with workspace members',
                          )
                        : kbText(
                            context,
                            '设为私有（仅自己可见）',
                            'Make private (owner only)',
                          ),
                  ),
                ),
              ],
            )
          else
            const SizedBox(width: 40),
        ],
      ),
    );
  }

  Widget _message(String message, {VoidCallback? retry}) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.menu_book_outlined,
                size: 34,
                color: KnowledgeBaseStyle.of(context).muted,
              ),
              const SizedBox(height: 12),
              Text(
                message,
                style: KnowledgeBaseStyle.of(context).label,
                textAlign: TextAlign.center,
              ),
              if (retry != null) ...[
                const SizedBox(height: 12),
                TextButton(
                  onPressed: retry,
                  child: Text(kbText(context, '重试', 'Retry')),
                ),
              ],
            ],
          ),
        ),
      );
}

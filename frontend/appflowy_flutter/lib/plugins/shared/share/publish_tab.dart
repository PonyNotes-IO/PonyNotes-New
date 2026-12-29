import 'package:appflowy/features/page_access_level/logic/page_access_level_bloc.dart';
import 'package:appflowy/features/share_tab/data/models/models.dart';
import 'package:appflowy/generated/flowy_svgs.g.dart';
import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:appflowy/plugins/database/application/tab_bar_bloc.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/copy_and_paste/clipboard_service.dart';
import 'package:appflowy/plugins/shared/share/publication_activity.dart';
import 'package:appflowy/plugins/shared/share/publish_color_extension.dart';
import 'package:appflowy/plugins/shared/share/publish_name_generator.dart';
import 'package:appflowy/plugins/shared/share/share_bloc.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:appflowy/util/string_extension.dart';
import 'package:appflowy/workspace/application/view/view_ext.dart';
import 'package:appflowy/workspace/presentation/widgets/dialogs.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flowy_infra_ui/flowy_infra_ui.dart';
import 'package:flowy_infra_ui/style_widget/hover.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

class PublishTab extends StatefulWidget {
  const PublishTab({super.key, required this.viewName});

  final String viewName;

  @override
  State<PublishTab> createState() => _PublishTabState();
}

class _PublishTabState extends State<PublishTab> {
  final Set<String> _excludedViews = {};

  Future<void> _submit() async {
    final bloc = context.read<ShareBloc>();
    final selectedIds = bloc.view.layout.isDatabaseView
        ? {
            bloc.view.id,
            ...?context
                .read<DatabaseTabBarBloc?>()
                ?.state
                .tabBars
                .where((tab) => !_excludedViews.contains(tab.viewId))
                .map((tab) => tab.viewId),
          }.toList()
        : <String>[];
    final state = bloc.state;
    final name = state.pathName.isNotEmpty
        ? state.pathName
        : await generatePublishName(
            bloc.view.id,
            state.viewName.orDefault(widget.viewName),
          );
    if (!mounted || bloc.isClosed) return;
    bloc.add(
      ShareEvent.publish(
        state.namespace,
        name,
        selectedIds,
      ),
    );
  }

  Future<void> _copy(String url) async {
    try {
      await getIt<ClipboardService>()
          .setData(ClipboardServiceData(plainText: url));
      if (mounted) {
        showToastNotification(
          message: LocaleKeys.shareAction_copyLinkSuccess.tr(),
        );
      }
    } catch (_) {
      if (mounted) {
        showToastNotification(
          message: LocaleKeys.shareAction_copyLinkFailed.tr(),
          type: ToastificationType.error,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final view = context.read<ShareBloc>().view;
    final readOnly = context.watch<PageAccessLevelBloc?>()?.state.accessLevel ==
        ShareAccessLevel.readOnly;
    final activity = PublicationActivity.instance;
    return BlocConsumer<ShareBloc, ShareState>(
      listenWhen: (before, after) =>
          before.publishResult != after.publishResult ||
          before.unpublishResult != after.unpublishResult,
      listener: (context, state) {
        if (state.unpublishResult?.isFailure ?? false) {
          showToastNotification(
            message: LocaleKeys.publish_unpublishFailed.tr(),
            type: ToastificationType.error,
          );
        } else if (state.publishResult?.isFailure == true &&
            state.publishResult!.getFailure().msg.isEmpty) {
          showToastNotification(
            message: LocaleKeys.publish_publishFailed.tr(),
            type: ToastificationType.error,
          );
        }
      },
      builder: (context, state) => ListenableBuilder(
        listenable: activity,
        builder: (context, _) {
          final reviewing = activity.reviewing(state.workspaceId, view.id);
          final disabled = readOnly ||
              !state.enablePublish ||
              activity.revoking(state.workspaceId, view.id);
          final failure = activity.reviewFailure(state.workspaceId, view.id);
          final reasons = publicationRisks(failure);
          final failed = failure != null;
          final preview = reviewing || (!state.isPublished && !failed);
          final title =
              state.viewName.orDefault(widget.viewName).orDefault('无标题');
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (reasons.isNotEmpty)
                _RiskReport(reasons: reasons, updating: state.isPublished)
              else if (failure != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      failure,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                )
              else ...[
                _Heading(success: !preview),
                if (preview) _PagePreview(title: title, view: view),
              ],
              if (view.layout.isDatabaseView && !reviewing) ...[
                _PublishDatabaseSelector(
                  view: view,
                  excludedViews: _excludedViews,
                  onToggle: (id) => setState(() {
                    if (!_excludedViews.remove(id)) _excludedViews.add(id);
                  }),
                ),
                const SizedBox(height: 12),
              ],
              if (reviewing)
                const _Reviewing()
              else if (state.isPublished)
                Row(
                  children: [
                    Expanded(
                      child: UnPublishButton(
                        onUnPublish: disabled
                            ? null
                            : () => context
                                .read<ShareBloc>()
                                .add(const ShareEvent.unPublish()),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: PublishButton(
                        onPublish: disabled ? null : _submit,
                        label: 'publish.update'.tr(),
                      ),
                    ),
                    if (state.url.isNotEmpty) ...[
                      const SizedBox(width: 10),
                      Tooltip(
                        message: LocaleKeys.shareAction_copyLink.tr(),
                        child: SizedBox.square(
                          dimension: 40,
                          child: OutlinedButton(
                            onPressed: () => _copy(state.url),
                            style: _outlineStyle(context),
                            child: Transform.rotate(
                              angle: -.78,
                              child: Icon(
                                Icons.link_rounded,
                                size: 21,
                                color: Theme.of(context).colorScheme.primary,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                )
              else
                PublishButton(
                  onPublish: disabled ? null : _submit,
                  label: failed
                      ? 'publish.retry'.tr()
                      : LocaleKeys.shareAction_publish.tr(),
                ),
              if (preview) const _VisibilityNotice(),
            ],
          );
        },
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading({required this.success});
  final bool success;

  @override
  Widget build(BuildContext context) {
    final colors = AppFlowyTheme.of(context).textColorScheme;
    return Padding(
      padding:
          EdgeInsets.only(top: success ? 24 : 12, bottom: success ? 24 : 12),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (success) ...[
                const Icon(
                  Icons.waving_hand_rounded,
                  size: 21,
                  color: Color(0xFFF4AE27),
                ),
                const SizedBox(width: 4),
              ],
              Flexible(
                child: Text(
                  success
                      ? 'publish.successTitle'.tr()
                      : LocaleKeys.shareAction_publishToTheWeb.tr(),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: colors.primary,
                    fontSize: 21,
                    height: 1.35,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            LocaleKeys.shareAction_publishToTheWebHint.tr(),
            textAlign: TextAlign.center,
            style:
                TextStyle(color: colors.secondary, fontSize: 14, height: 1.45),
          ),
        ],
      ),
    );
  }
}

class _PagePreview extends StatelessWidget {
  const _PagePreview({required this.title, required this.view});
  final String title;
  final ViewPB view;

  @override
  Widget build(BuildContext context) {
    final colors = AppFlowyTheme.of(context).textColorScheme;
    final edge = colors.primary.withValues(alpha: .09);
    final child = view.childViews.firstOrNull;
    return ExcludeSemantics(
      child: FractionallySizedBox(
        widthFactor: .84,
        child: Container(
          decoration: BoxDecoration(
            border: Border.all(color: edge),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                height: 30,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                color: colors.primary.withValues(alpha: .045),
                child: Row(
                  children: [
                    for (var i = 0; i < 3; ++i)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Icon(
                          Icons.circle,
                          size: 10,
                          color: colors.primary.withValues(alpha: .18),
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 22, 20, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 23,
                        height: 1.35,
                        color: colors.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Icon(
                          Icons.article_outlined,
                          color: colors.primary.withValues(alpha: .24),
                          size: 24,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            child?.name.orDefault('无标题') ??
                                'publish.subpage'.tr(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              color: colors.primary.withValues(alpha: .36),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Reviewing extends StatelessWidget {
  const _Reviewing();
  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFFFF916E)
        : Theme.of(context).colorScheme.primary;
    return Semantics(
      liveRegion: true,
      child: Container(
        constraints: const BoxConstraints(minHeight: 40),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: accent.withValues(alpha: .1),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          'publish.reviewing'.tr(),
          style: TextStyle(
            color: accent,
            fontSize: 17,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _VisibilityNotice extends StatelessWidget {
  const _VisibilityNotice();
  @override
  Widget build(BuildContext context) {
    final color = AppFlowyTheme.of(context).textColorScheme.secondary;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 16, 10, 4),
      child: Row(
        children: [
          Icon(Icons.info_outline_rounded, size: 17, color: color),
          const SizedBox(width: 20),
          Expanded(
            child: Text(
              'publish.publicNotice'.tr(),
              style: TextStyle(fontSize: 12, height: 1.45, color: color),
            ),
          ),
        ],
      ),
    );
  }
}

class _RiskReport extends StatelessWidget {
  const _RiskReport({required this.reasons, required this.updating});
  final List<String> reasons;
  final bool updating;

  @override
  Widget build(BuildContext context) {
    final colors = AppFlowyTheme.of(context).textColorScheme;
    return Semantics(
      liveRegion: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 19),
          Text(
            (updating ? 'publish.updateRisk' : 'publish.firstRisk').tr(),
            style: TextStyle(
              color: colors.primary,
              fontSize: 16,
              height: 1.45,
              fontWeight: FontWeight.w500,
            ),
          ),
          Container(
            margin: const EdgeInsets.only(top: 14, bottom: 20),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            decoration: BoxDecoration(
              color: colors.primary.withValues(alpha: .035),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (index, reason) in reasons.indexed)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Text(
                      '${index + 1}. $reason',
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.45,
                        color: colors.primary,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

ButtonStyle _outlineStyle(BuildContext context) => OutlinedButton.styleFrom(
      foregroundColor: AppFlowyTheme.of(context).textColorScheme.primary,
      side: BorderSide(color: ShareMenuColors.borderColor(context)),
      padding: EdgeInsets.zero,
      minimumSize: const Size(0, 40),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    );

class UnPublishButton extends StatelessWidget {
  const UnPublishButton({super.key, required this.onUnPublish});
  final VoidCallback? onUnPublish;

  @override
  Widget build(BuildContext context) => OutlinedButton(
        onPressed: onUnPublish,
        style: _outlineStyle(context),
        child: Text(
          LocaleKeys.shareAction_unPublish.tr(),
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 16),
        ),
      );
}

class PublishButton extends StatelessWidget {
  const PublishButton({
    super.key,
    required this.onPublish,
    required this.label,
  });
  final VoidCallback? onPublish;
  final String label;

  @override
  Widget build(BuildContext context) => FilledButton(
        onPressed: onPublish,
        style: FilledButton.styleFrom(
          backgroundColor: Theme.of(context).colorScheme.primary,
          foregroundColor: Colors.white,
          minimumSize: const Size(0, 40),
          padding: const EdgeInsets.symmetric(horizontal: 6),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
        ),
      );
}

class _PublishDatabaseSelector extends StatelessWidget {
  const _PublishDatabaseSelector({
    required this.view,
    required this.excludedViews,
    required this.onToggle,
  });

  final ViewPB view;
  final Set<String> excludedViews;
  final ValueChanged<String> onToggle;

  @override
  Widget build(BuildContext context) {
    final tabs = context.watch<DatabaseTabBarBloc?>()?.state.tabBars ??
        [DatabaseTabBar(view: view)];
    final borderColor = Theme.of(context).hintColor.withValues(alpha: 0.3);
    final count =
        tabs.where((tab) => !excludedViews.contains(tab.viewId)).length;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: ShapeDecoration(
        shape: RoundedRectangleBorder(
          side: BorderSide(color: borderColor),
          borderRadius: BorderRadius.circular(8),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const VSpace(10),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: FlowyText(
              LocaleKeys.publish_database.plural(count).tr(),
              color: Theme.of(context).hintColor,
              fontSize: 13,
            ),
          ),
          const VSpace(10),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Divider(color: borderColor, thickness: 1, height: 1),
          ),
          const VSpace(10),
          for (final tab in tabs)
            _DatabaseSelectorItem(
              tabBar: tab,
              isSelected: !excludedViews.contains(tab.viewId),
              isPrimaryDatabase: tab.viewId == view.id,
              onTap: () {
                if (tab.viewId == view.id) {
                  showToastNotification(
                    message:
                        LocaleKeys.publish_unableToDeselectPrimaryDatabase.tr(),
                  );
                } else {
                  onToggle(tab.viewId);
                }
              },
            ),
        ],
      ),
    );
  }
}

class _DatabaseSelectorItem extends StatelessWidget {
  const _DatabaseSelectorItem({
    required this.tabBar,
    required this.isSelected,
    required this.onTap,
    required this.isPrimaryDatabase,
  });

  final DatabaseTabBar tabBar;
  final bool isSelected;
  final VoidCallback onTap;
  final bool isPrimaryDatabase;

  @override
  Widget build(BuildContext context) {
    Widget child = _buildItem(context);

    if (!isPrimaryDatabase) {
      child = FlowyHover(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: child,
        ),
      );
    } else {
      child = FlowyTooltip(
        message: LocaleKeys.publish_mustSelectPrimaryDatabase.tr(),
        child: MouseRegion(
          cursor: SystemMouseCursors.forbidden,
          child: child,
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      child: child,
    );
  }

  Widget _buildItem(BuildContext context) {
    final svg = isPrimaryDatabase
        ? FlowySvgs.unable_select_s
        : isSelected
            ? FlowySvgs.check_filled_s
            : FlowySvgs.uncheck_s;
    final blendMode = isPrimaryDatabase ? BlendMode.srcIn : null;
    return Container(
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          FlowySvg(
            svg,
            blendMode: blendMode,
            size: const Size.square(18),
          ),
          const HSpace(9.0),
          FlowySvg(
            tabBar.view.layout.icon,
            size: const Size.square(16),
          ),
          const HSpace(6.0),
          FlowyText.regular(
            tabBar.view.name,
            fontSize: 14,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

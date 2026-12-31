import 'dart:convert';

import 'package:appflowy/generated/flowy_svgs.g.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_cubit.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_service.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_settings.dart';
import 'package:appflowy/shared/af_icon_button.dart';
import 'package:appflowy/shared/icon_emoji_picker/flowy_icon_emoji_picker.dart';
import 'package:appflowy/shared/icon_emoji_picker/icon_picker.dart';
import 'package:appflowy/shared/settings/dropdown_overlay.dart';
import 'package:appflowy/shared/settings/rounded_dropdown.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/space/space_icon_popup.dart';
import 'package:appflowy/workspace/presentation/widgets/dialog_v2.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flowy_infra_ui/flowy_infra_ui.dart'
    show AppFlowyPopover, FlowyText, PopoverController, PopoverTriggerFlags;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:uuid/uuid.dart';

enum _Action { favorite, rename, duplicate, icon, settings, delete }

Future<void> showKnowledgeBaseSettings(
  BuildContext context,
  KnowledgeBase base,
) async {
  final cubit = context.read<KnowledgeBaseCubit>();
  final changed = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => KnowledgeBaseSettings(
      base: base,
      service: cubit.service,
      onVisibility: () =>
          showKnowledgeBaseVisibility(dialogContext, base, cubit.service),
    ),
  );
  if (changed == true && !cubit.isClosed) await cubit.load();
}

Future<bool> showKnowledgeBaseVisibility(
  BuildContext context,
  KnowledgeBase base,
  KnowledgeBaseService service,
) async =>
    await showDialog<Map<String, dynamic>>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _BaseActionDialog(
        action: _Action.settings,
        base: base,
        service: service,
      ),
    ) !=
    null;

class KnowledgeBaseIcon extends StatelessWidget {
  const KnowledgeBaseIcon({
    super.key,
    required this.base,
    this.fallback,
    required this.size,
    this.color,
  });

  static const defaultIcon =
      FlowySvgData('assets/images/icons/sidebar_knowledge_base.svg');

  final KnowledgeBase base;
  final IconData? fallback;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final icon = base.icon;
    if (icon != null && base.iconColor == null && icon.characters.length == 1) {
      return SizedBox.square(
        dimension: size,
        child: FlowyText.emoji(icon, fontSize: size, lineHeight: 1),
      );
    }
    final iconColor = int.tryParse(base.iconColor ?? '');
    if (icon != null && iconColor != null) {
      if (builtInSpaceIcons.contains(icon)) {
        return FlowySvg(
          FlowySvgData('assets/flowy_icons/16x/$icon.svg'),
          size: Size.square(size),
          color: Color(iconColor),
        );
      }
      if (kIconGroups == null) {
        return FutureBuilder(
          future: loadIconGroups(),
          builder: (_, snapshot) =>
              snapshot.hasData ? _icon(icon, iconColor) : _fallback(),
        );
      }
      return _icon(icon, iconColor);
    }
    return _fallback();
  }

  Widget _icon(String name, int tint) {
    final svg = kIconGroups?.findSvgContent(name);
    return svg == null
        ? _fallback()
        : FlowySvg.string(svg, size: Size.square(size), color: Color(tint));
  }

  Widget _fallback() {
    return fallback == null
        ? FlowySvg(defaultIcon, size: Size.square(size), color: color)
        : Icon(fallback, size: size, color: color);
  }
}

class KnowledgeBaseActions extends StatefulWidget {
  const KnowledgeBaseActions({
    super.key,
    required this.base,
    required this.iconColor,
    required this.onOpenChanged,
    required this.onDuplicated,
  });

  final KnowledgeBase base;
  final Color iconColor;
  final ValueChanged<bool> onOpenChanged;
  final ValueChanged<KnowledgeBase> onDuplicated;

  @override
  State<KnowledgeBaseActions> createState() => _KnowledgeBaseActionsState();
}

class _KnowledgeBaseActionsState extends State<KnowledgeBaseActions> {
  final _picker = PopoverController();

  Future<void> _update(_Action action, Map<String, dynamic> changes) async {
    final cubit = context.read<KnowledgeBaseCubit>();
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await cubit.service
          .post(action.name, {...widget.base.target, ...changes});
    } catch (error) {
      if (messenger != null && messenger.mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text(kbError(messenger.context, error))),
        );
      }
      return;
    }
    if (!cubit.isClosed) await cubit.load();
  }

  void _changeIcon(SelectedEmojiIconResult result) {
    _picker.close();
    if (result.data.isEmpty) {
      _update(_Action.icon, {'icon': null});
    } else if (result.type == FlowyIconType.emoji) {
      _update(_Action.icon, {'icon': result.emoji});
    } else {
      final data = IconsData.fromJson(jsonDecode(result.emoji));
      _update(_Action.icon, {
        'icon': '${data.groupName}/${data.iconName}',
        'icon_color': data.color,
      });
    }
  }

  Future<void> _select(_Action action) async {
    final base = widget.base;
    final cubit = context.read<KnowledgeBaseCubit>();
    if (action == _Action.favorite) {
      return _update(action, {'is_favorite': !base.isFavorite});
    } else if (action == _Action.settings) {
      return showKnowledgeBaseSettings(context, base);
    } else {
      final onDuplicated = widget.onDuplicated;
      final result = await showDialog<Map<String, dynamic>>(
        context: context,
        barrierColor: action == _Action.rename
            ? AppFlowyTheme.of(context).surfaceColorScheme.overlay
            : null,
        barrierDismissible: false,
        builder: (_) => _BaseActionDialog(
          action: action,
          base: base,
          service: cubit.service,
        ),
      );
      if (result == null || cubit.isClosed) return;
      if (action == _Action.duplicate) {
        onDuplicated(
          KnowledgeBase.fromJson(result['base'] as Map<String, dynamic>),
        );
      }
    }
    if (!cubit.isClosed) await cubit.load();
  }

  @override
  Widget build(BuildContext context) {
    final base = widget.base;
    final theme = Theme.of(context);
    final colors = AppFlowyTheme.of(context);
    final fills = colors.fillColorScheme;
    final menu = AFPopupMenuButton<_Action>(
      tooltip: kbText(context, '管理知识库', 'Manage knowledge base'),
      padding: EdgeInsets.zero,
      style: ButtonStyle(
        overlayColor: WidgetStateProperty.fromMap({
          WidgetState.pressed: Colors.transparent,
          WidgetState.hovered | WidgetState.focused: fills.contentHover,
        }),
      ),
      position: PopupMenuPosition.under,
      color: colors.surfaceColorScheme.layer01,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.black.withValues(alpha: 0.14),
      elevation: 4,
      constraints: const BoxConstraints(minWidth: 176, maxWidth: 176),
      menuPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(9),
        side: BorderSide(
          color: theme.colorScheme.onSurface.withValues(alpha: 0.06),
        ),
      ),
      icon: Icon(Icons.more_horiz, size: 17, color: widget.iconColor),
      onOpened: () => widget.onOpenChanged(true),
      onCanceled: () => widget.onOpenChanged(false),
      onSelected: (action) {
        if (action == _Action.icon) {
          _picker.show();
          return;
        }
        _select(action);
        widget.onOpenChanged(false);
      },
      itemBuilder: (context) => [
        for (final (action, icon, label, enabled) in [
          (
            _Action.favorite,
            base.isFavorite ? FlowySvgs.unfavorite_s : FlowySvgs.favorite_s,
            base.isFavorite
                ? kbText(context, '取消收藏', 'Remove favorite')
                : kbText(context, '收藏', 'Add favorite'),
            true,
          ),
          (
            _Action.rename,
            FlowySvgs.view_item_rename_s,
            kbText(context, '重命名', 'Rename'),
            base.canManage,
          ),
          (
            _Action.duplicate,
            FlowySvgs.duplicate_s,
            kbText(context, '创建副本', 'Duplicate'),
            base.canManage && base.ready,
          ),
          (
            _Action.icon,
            FlowySvgs.change_icon_s,
            kbText(context, '更改图标', 'Change icon'),
            base.canManage,
          ),
          (
            _Action.settings,
            FlowySvgs.settings_s,
            kbText(context, '设置', 'Settings'),
            base.canManage,
          ),
          (
            _Action.delete,
            FlowySvgs.trash_s,
            kbText(context, '删除', 'Delete'),
            base.canDelete,
          ),
        ]) ...[
          if (action == _Action.delete)
            PopupMenuDivider(
              height: 10,
              thickness: 1,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.06),
            ),
          PopupMenuItem(
            value: action,
            enabled: enabled,
            height: 28,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                FlowySvg(
                  icon,
                  size: const Size.square(16),
                  color: !enabled
                      ? theme.disabledColor
                      : action == _Action.delete
                          ? const Color(0xFFF64D8B)
                          : theme.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: enabled
                          ? colors.textColorScheme.primary
                          : theme.disabledColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
    return AppFlowyPopover(
      controller: _picker,
      triggerActions: PopoverTriggerFlags.none,
      constraints: BoxConstraints.loose(const Size(360, 432)),
      margin: EdgeInsets.zero,
      offset: const Offset(0, -40),
      onClose: () => widget.onOpenChanged(false),
      popupBuilder: (_) => FlowyIconEmojiPicker(onSelectedEmoji: _changeIcon),
      child: menu,
    );
  }
}

class _BaseActionDialog extends StatefulWidget {
  const _BaseActionDialog({
    required this.action,
    required this.base,
    required this.service,
  });

  final _Action action;
  final KnowledgeBase base;
  final KnowledgeBaseService service;

  @override
  State<_BaseActionDialog> createState() => _BaseActionDialogState();
}

class _BaseActionDialogState extends State<_BaseActionDialog> {
  late String _visibility = widget.base.visibility;
  final _requestId = const Uuid().v4();
  bool _saving = false;
  String? _error;

  Future<void> _save([String? name]) async {
    if (_saving) return;
    final action = widget.action;
    setState(() {
      _saving = true;
      _error = null;
    });
    final suffix = kbText(context, ' 副本', ' Copy');
    try {
      final result = await widget.service.post(
        action == _Action.settings ? 'visibility' : action.name,
        {
          ...widget.base.target,
          if (action == _Action.rename) 'name': name,
          if (action == _Action.settings) 'visibility': _visibility,
          if (action == _Action.duplicate) ...{
            'name': String.fromCharCodes(
                  widget.base.name.runes.take(100 - suffix.length),
                ) +
                suffix,
            'request_id': _requestId,
          },
        },
      );
      if (mounted) Navigator.of(context).pop(result);
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = kbError(context, error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final action = widget.action;
    final title = switch (action) {
      _Action.rename => kbText(context, '重命名知识库', 'Rename knowledge base'),
      _Action.settings => kbText(context, '知识库设置', 'Knowledge base settings'),
      _Action.duplicate => kbText(context, '创建副本', 'Duplicate'),
      _Action.delete => kbText(context, '删除知识库', 'Delete knowledge base'),
      _Action.favorite ||
      _Action.icon =>
        throw StateError('$action has no dialog'),
    };
    if (action == _Action.rename) {
      return PopScope(
        canPop: !_saving,
        child: AFTextFieldDialog(
          title: title,
          initialValue: widget.base.name,
          hintText: kbText(context, '知识库名称', 'Knowledge base name'),
          maxLength: 100,
          confirmLabel: _saving
              ? kbText(context, '处理中…', 'Working…')
              : kbText(context, '保存', 'Save'),
          busy: _saving,
          errorText: _error,
          onSubmit: _save,
        ),
      );
    }
    final content = switch (action) {
      _Action.settings => roundedDropdownFormField<String>(
          context: context,
          initialValue: _visibility,
          decoration: dropdownDecoration(
            context,
            kbText(context, '可见性', 'Visibility'),
          ),
          items: [
            DropdownMenuItem(
              value: 'private',
              child: Text(kbText(context, '私有 · 仅自己可见', 'Private · Only you')),
            ),
            DropdownMenuItem(
              value: 'shared',
              child: Text(
                kbText(context, '共享 · 空间成员可见', 'Shared · Workspace members'),
              ),
            ),
          ],
          onChanged:
              _saving ? null : (value) => _visibility = value ?? _visibility,
        ),
      _Action.duplicate => Text(
          kbText(
            context,
            '将创建「${widget.base.name}」的私有副本，并保留知识库设置和图标。文件、数据源和 Wiki 页面不随副本复制。',
            'Create a private copy of “${widget.base.name}” with its settings and icon. Files, data sources, and Wiki pages stay in the original.',
          ),
        ),
      _Action.delete => Text(
          kbText(
            context,
            '确定永久删除「${widget.base.name}」及其中的资料？此操作无法撤销。',
            'Permanently delete “${widget.base.name}” and its contents? This cannot be undone.',
          ),
        ),
      _Action.favorite ||
      _Action.icon ||
      _Action.rename =>
        const SizedBox.shrink(),
    };
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        scrollable: true,
        title: Text(title),
        content: SizedBox(
          width: 320,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              IgnorePointer(ignoring: _saving, child: content),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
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
            style: action == _Action.delete
                ? FilledButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.error,
                  )
                : null,
            onPressed: _saving ? null : _save,
            child: Text(
              _saving
                  ? kbText(context, '处理中…', 'Working…')
                  : switch (action) {
                      _Action.delete => kbText(context, '删除', 'Delete'),
                      _Action.duplicate => kbText(context, '创建', 'Create'),
                      _ => kbText(context, '保存', 'Save'),
                    },
            ),
          ),
        ],
      ),
    );
  }
}

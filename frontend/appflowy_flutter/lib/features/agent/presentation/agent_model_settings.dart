import 'dart:async';

import 'package:appflowy/shared/settings/show_settings.dart';
import 'package:appflowy/workspace/application/settings/settings_dialog_bloc.dart';
import 'package:appflowy/mobile/presentation/setting/ai_internal/mobile_internal_ai_provider_page.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter/material.dart';
import 'package:flowy_svg/flowy_svg.dart';
import 'package:appflowy/features/ai_internal/application/ai_provider_config.dart';
import 'package:appflowy/workspace/presentation/widgets/dialogs.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:appflowy/workspace/application/user/user_workspace_bloc.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../application/agent_credits.dart';
import '../application/agent_model_preferences.dart';
import '../application/agent_internal_service.dart';
import 'agent_hover_details.dart';

Future<void> openAgentModelSettings(BuildContext context) async {
  final platform = Theme.of(context).platform;
  if (platform == TargetPlatform.android || platform == TargetPlatform.iOS) {
    await context.push(MobileInternalAiProviderPage.routeName);
  } else {
    final bloc = context.read<UserWorkspaceBloc>();
    await showSettingsDialog(
      context,
      bloc.state.userProfile,
      bloc,
      SettingsPage.aiProvider,
    );
  }
}

class AgentModelSettingsButton extends StatefulWidget {
  const AgentModelSettingsButton({
    super.key,
    this.enabled = true,
    this.onChanged,
    this.currentConfig,
    this.currentThinking,
    this.internalService,
    this.workspaceId,
    this.collaborative = false,
  });
  final bool enabled;
  final AiProviderConfig? currentConfig;
  final String? currentThinking;
  final AgentInternalService? internalService;
  final String? workspaceId;
  final bool collaborative;
  final Future<void> Function(AiProviderConfig config, String thinking)?
      onChanged;

  @override
  State<AgentModelSettingsButton> createState() =>
      _AgentModelSettingsButtonState();
}

class _AgentModelSettingsButtonState extends State<AgentModelSettingsButton> {
  AiProviderConfig active = const AiProviderConfig();
  List<AiProviderConfig> profiles = [];
  List<AiProviderConfig> internalModels = [];
  String? internalError;
  String? customError;
  bool loadingInternal = true;
  late final internal = widget.internalService ?? AgentInternalService();
  String thinking = AgentModelPreferences.defaultLevel;
  bool updating = false;
  int loadGeneration = 0;
  final modelMenuHeaderKey = GlobalKey();
  String? loadedWorkspaceId;
  bool loaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final workspaceId = widget.workspaceId ??
        context
            .watch<UserWorkspaceBloc?>()
            ?.state
            .currentWorkspace
            ?.workspaceId;
    if (!loaded || loadedWorkspaceId != workspaceId) {
      loaded = true;
      loadedWorkspaceId = workspaceId;
      _load();
    }
  }

  @override
  void didUpdateWidget(covariant AgentModelSettingsButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.currentConfig != null &&
        widget.currentConfig != oldWidget.currentConfig) {
      active = widget.currentConfig!;
    }
    if (widget.currentThinking != null) thinking = widget.currentThinking!;
    if (oldWidget.workspaceId != widget.workspaceId ||
        oldWidget.collaborative != widget.collaborative) {
      active = const AiProviderConfig();
      profiles = [];
      _load();
    }
  }

  Future<void> _load({AiProviderConfig? selected}) async {
    final generation = ++loadGeneration;
    try {
      var config = selected ?? widget.currentConfig ?? const AiProviderConfig();
      final workspaceId = widget.workspaceId ??
          context
              .read<UserWorkspaceBloc?>()
              ?.state
              .currentWorkspace
              ?.workspaceId;
      final saved = widget.collaborative
          ? <AiProviderConfig>[]
          : await internal.legacyProfiles();
      List<AiProviderConfig> shared = [];
      String? customFailure;
      if (workspaceId != null) {
        try {
          shared = (await internal.customModels(workspaceId,
                  personal: !widget.collaborative))
              .map(AgentInternalService.customConfig)
              .toList();
        } catch (_) {
          customFailure = '自定义模型加载失败，重新打开菜单重试';
        }
      }
      saved.removeWhere(
        (p) => shared
            .any((m) => m.baseUrl == p.baseUrl && m.modelName == p.modelName),
      );
      saved.insertAll(0, shared);
      final requested = selected ?? widget.currentConfig;
      final current = requested != null &&
              requested.customModelId.isNotEmpty &&
              customFailure == null
          ? shared
              .where((m) => m.customModelId == requested.customModelId)
              .firstOrNull
          : requested;
      final invalid = requested?.isComplete == true &&
          (current == null ||
              (widget.collaborative &&
                  !requested!.isInternal &&
                  requested.customModelId.isEmpty));
      if (invalid) {
        config = const AiProviderConfig();
        customFailure = '原模型不适用于当前对话，请重新选择';
      }
      final level =
          widget.currentThinking ?? await AgentModelPreferences.loadThinking();
      if (!mounted || generation != loadGeneration) return;
      if (loadingInternal) {
        setState(() {
          active = config;
          profiles = saved;
          thinking = level;
        });
      }
      List<AiProviderConfig> managed = [];
      String? failure;
      try {
        managed = await internal.models();
        if (!invalid) {
          config = current ??
              await internal.preferred(
                available: managed,
                workspaceId: workspaceId,
                collaborative: widget.collaborative,
              );
        }
      } catch (e) {
        failure = '$e'.replaceFirst('Bad state: ', '');
        if (requested == null &&
            (workspaceId != null || !widget.collaborative)) {
          try {
            config = await internal.preferred(
              available: managed,
              workspaceId: workspaceId,
              collaborative: widget.collaborative,
            );
          } catch (_) {
            // Keep the model unselected if account identification failed.
          }
        }
      }
      if (!mounted || generation != loadGeneration) return;
      setState(() {
        active = config;
        internalModels = managed;
        internalError = failure;
        customError = customFailure;
        loadingInternal = false;
      });
      if (invalid && identical(widget.currentConfig, requested)) {
        await widget.onChanged?.call(config, level);
      }
      // A gateway key can serve several models; offer each one under the same endpoint and key.
      final seen = {for (final p in saved) '${p.baseUrl}|${p.modelName}'};
      for (final endpoint in {
        for (final p in saved.where((p) => p.customModelId.isEmpty))
          '${p.baseUrl}|${p.apiKey}': p,
      }.values.toList()) {
        for (final model in await fetchGatewayModels(endpoint)) {
          if (seen.add('${endpoint.baseUrl}|$model')) {
            saved.add(endpoint.copyWith(modelName: model));
          }
        }
      }
      if (!mounted || generation != loadGeneration) return;
      setState(() {
        active = config;
        profiles = saved;
        internalModels = managed;
        internalError = failure;
        customError = customFailure;
        loadingInternal = false;
        thinking = level;
      });
    } catch (e) {
      if (mounted) setState(() => loadingInternal = false);
      _error(e);
    }
  }

  void _error(Object error) {
    if (mounted) {
      showToastNotification(message: '$error', type: ToastificationType.error);
    }
  }

  Future<void> _select(AiProviderConfig config, String level) async {
    if (updating) return;
    final sharedWorkspace =
        widget.collaborative ? widget.workspaceId ?? loadedWorkspaceId : null;
    if (widget.collaborative && sharedWorkspace == null) return;
    ++loadGeneration;
    final previous = active;
    final previousThinking = thinking;
    setState(() => updating = true);
    try {
      await internal.select(config, collaborativeWorkspaceId: sharedWorkspace);
      await AgentModelPreferences.saveThinking(level);
      await widget.onChanged?.call(config, level);
      if (mounted) {
        setState(() {
          active = config;
          thinking = level;
        });
        unawaited(_load(selected: config));
      }
    } catch (e) {
      try {
        if (previous.isComplete) {
          await internal.select(previous,
              collaborativeWorkspaceId: sharedWorkspace);
        }
        await AgentModelPreferences.saveThinking(previousThinking);
        await _load(selected: previous);
        _error(e);
      } catch (restoreError) {
        _error('模型切换失败：$e；配置恢复失败，请重新选择模型：$restoreError');
      }
    } finally {
      if (mounted) setState(() => updating = false);
    }
  }

  Future<void> _custom() async {
    await openAgentModelSettings(context);
    if (!mounted) return;
    await _load();
    if (mounted && active.isComplete) await _select(active, thinking);
  }

  Widget _heading(String label, {Key? key}) => Padding(
        key: key,
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
        child: Text(
          label,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                fontSize: 11,
                color: AppFlowyTheme.of(context)
                    .textColorScheme
                    .primary
                    .withValues(alpha: .45),
              ),
        ),
      );

  Widget _modelItem(AiProviderConfig config) {
    final color = AppFlowyTheme.of(context).textColorScheme.primary;
    final selected = config.isInternal == active.isInternal &&
        config.customModelId == active.customModelId &&
        config.modelName == active.modelName &&
        (config.isInternal || config.baseUrl == active.baseUrl);
    final name = config.modelName.toLowerCase();
    final brand = name.contains('deepseek')
        ? 'deepseek'
        : name.contains('glm') || name.contains('zhipu')
            ? 'zai'
            : null;
    final item = Semantics(
      selected: selected,
      child: MenuItemButton(
        onPressed: widget.enabled && !updating
            ? () => _select(config, thinking)
            : null,
        style: MenuItemButton.styleFrom(
          backgroundColor: selected ? color.withValues(alpha: .08) : null,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        ),
        leadingIcon: brand == null
            ? Icon(Icons.auto_awesome_outlined, size: 14, color: color)
            : FlowySvg(
                FlowySvgData('assets/images/setting/model_$brand.svg'),
                size: const Size.square(14),
                color: color,
              ),
        trailingIcon: selected
            ? Icon(Icons.check, size: 14, color: color)
            : const SizedBox(width: 14),
        overflowAxis: Axis.vertical,
        child: Text(
          config.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
    return config.isInternal
        ? Tooltip(message: config.label, child: item)
        : AgentHoverDetails(
            key: ValueKey(
              config.customModelId.isEmpty
                  ? '${config.baseUrl}|${config.modelName}'
                  : 'custom:${config.customModelId}',
            ),
            title: config.label,
            creator:
                config.creatorName.trim().isEmpty ? '未知' : config.creatorName,
            cardKey: const ValueKey('agent-model-details'),
            menuHeaderKey: modelMenuHeaderKey,
            child: item,
          );
  }

  int get _thinkingIndex {
    final index = AgentModelPreferences.levels.indexOf(thinking);
    return index < 0
        ? AgentModelPreferences.levels
            .indexOf(AgentModelPreferences.defaultLevel)
        : index;
  }

  Widget _thinkingItem(int index) {
    final foreground = AppFlowyTheme.of(context).textColorScheme.primary;
    final level = AgentModelPreferences.levels[index];
    final selected = index == _thinkingIndex;
    return Semantics(
      selected: selected,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: MenuItemButton(
          key: ValueKey('agent-thinking-$level'),
          autofocus: selected,
          onPressed:
              widget.enabled && !updating ? () => _select(active, level) : null,
          style: MenuItemButton.styleFrom(
            foregroundColor: foreground.withValues(alpha: .8),
            backgroundColor:
                selected ? foreground.withValues(alpha: .08) : null,
            overlayColor: foreground.withValues(alpha: .06),
            textStyle: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontSize: 10,
                  height: 1.2,
                ),
            minimumSize: const Size(0, 18),
            padding: const EdgeInsets.symmetric(horizontal: 6),
            visualDensity: VisualDensity.standard,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
          ),
          trailingIcon: selected
              ? Icon(
                  Icons.check,
                  size: 12,
                  color: foreground.withValues(alpha: .8),
                )
              : const SizedBox(width: 12),
          child: Text(AgentModelPreferences.labels[index]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    final foreground = theme.textColorScheme.primary;
    final textStyle =
        Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 12);
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        MenuButtonTheme(
          data: MenuButtonThemeData(
            style: MenuItemButton.styleFrom(
              foregroundColor: foreground,
              iconColor: foreground,
              textStyle: textStyle,
              minimumSize: const Size(0, 26),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              visualDensity: VisualDensity.standard,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
          child: MenuAnchor(
            crossAxisUnconstrained: false,
            style: MenuStyle(
              backgroundColor:
                  WidgetStatePropertyAll(theme.surfaceColorScheme.layer01),
              surfaceTintColor:
                  const WidgetStatePropertyAll(Colors.transparent),
              elevation: const WidgetStatePropertyAll(8),
              padding: const WidgetStatePropertyAll(EdgeInsets.all(6)),
              minimumSize: const WidgetStatePropertyAll(Size(224, 0)),
              maximumSize:
                  const WidgetStatePropertyAll(Size(224, double.infinity)),
              side: WidgetStatePropertyAll(
                BorderSide(color: foreground.withValues(alpha: .12)),
              ),
              shape: WidgetStatePropertyAll(
                RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              alignment: AlignmentDirectional.bottomEnd,
            ),
            alignmentOffset: const Offset(-224, 8),
            onOpen: _load,
            menuChildren: [
              _heading('平台模型', key: modelMenuHeaderKey),
              if (loadingInternal ||
                  internalError != null ||
                  internalModels.isEmpty)
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  child: Text(
                    loadingInternal ? '正在加载平台模型…' : internalError ?? '暂无可用平台模型',
                    style: textStyle?.copyWith(
                      color: foreground.withValues(alpha: .55),
                    ),
                  ),
                ),
              ...internalModels.map(_modelItem),
              if (widget.collaborative ||
                  profiles.isNotEmpty ||
                  customError != null) ...[
                const SizedBox(height: 4),
                _heading(widget.collaborative ? '工作区共享模型' : '我的自定义模型'),
                if (customError != null)
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Text(customError!, style: textStyle),
                  ),
                if (widget.collaborative &&
                    profiles.isEmpty &&
                    customError == null &&
                    !loadingInternal)
                  _heading('工作区主人尚未共享模型'),
                ...profiles.map(_modelItem),
              ],
              Divider(height: 9, color: foreground.withValues(alpha: .08)),
              MenuItemButton(
                onPressed: widget.enabled && !updating ? _custom : null,
                leadingIcon: const Icon(Icons.edit_outlined, size: 14),
                child: const Text('管理我的模型'),
              ),
            ],
            builder: (context, controller, child) => Tooltip(
              message: '选择模型',
              child: TextButton(
                onPressed: widget.enabled && !updating
                    ? () => controller.isOpen
                        ? controller.close()
                        : controller.open()
                    : null,
                style: TextButton.styleFrom(
                  foregroundColor: foreground,
                  textStyle: textStyle,
                  minimumSize: const Size(0, 30),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 160),
                        child: Text(
                          active.isComplete
                              ? active.label
                              : loadingInternal
                                  ? '加载模型…'
                                  : '选择模型',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      controller.isOpen ? Icons.expand_less : Icons.expand_more,
                      size: 14,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (active.supportsReasoning)
          MenuAnchor(
            crossAxisUnconstrained: false,
            alignmentOffset: const Offset(-90, 8),
            style: MenuStyle(
              backgroundColor: WidgetStatePropertyAll(
                Theme.of(context).brightness == Brightness.dark
                    ? const Color(0xFF262626)
                    : theme.surfaceColorScheme.layer01,
              ),
              surfaceTintColor:
                  const WidgetStatePropertyAll(Colors.transparent),
              elevation: const WidgetStatePropertyAll(8),
              padding: const WidgetStatePropertyAll(EdgeInsets.all(6)),
              minimumSize: const WidgetStatePropertyAll(Size(90, 0)),
              maximumSize:
                  const WidgetStatePropertyAll(Size(90, double.infinity)),
              side: WidgetStatePropertyAll(
                BorderSide(color: foreground.withValues(alpha: .12)),
              ),
              shape: WidgetStatePropertyAll(
                RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              alignment: AlignmentDirectional.bottomEnd,
            ),
            menuChildren: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                child: Text(
                  '思考强度',
                  style: textStyle?.copyWith(
                    fontSize: 10,
                    height: 1.4,
                    color: foreground.withValues(alpha: .45),
                  ),
                ),
              ),
              Divider(height: 1, color: foreground.withValues(alpha: .06)),
              for (var i = 0; i < AgentModelPreferences.levels.length; i++)
                _thinkingItem(i),
            ],
            builder: (context, controller, child) => Tooltip(
              message: '思考强度',
              child: TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: foreground,
                  textStyle: textStyle,
                  minimumSize: const Size(0, 30),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: widget.enabled && !updating
                    ? () => controller.isOpen
                        ? controller.close()
                        : controller.open()
                    : null,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(AgentModelPreferences.labels[_thinkingIndex]),
                    const SizedBox(width: 4),
                    Icon(
                      controller.isOpen ? Icons.expand_less : Icons.expand_more,
                      size: 14,
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

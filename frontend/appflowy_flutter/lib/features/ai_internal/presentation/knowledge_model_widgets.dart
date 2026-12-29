import 'dart:convert';
import 'package:appflowy/features/ai_internal/application/knowledge_model_service.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_service.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flowy_svg/flowy_svg.dart';
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

const modelAccent = Color(0xFFFF3800);

ThemeData modelControlsTheme(BuildContext context) {
  final base = Theme.of(context);
  final appTheme = AppFlowyTheme.of(context);
  final text = appTheme.textColorScheme.primary;
  final surface = appTheme.backgroundColorScheme.primary;
  final feedback = text.withValues(alpha: .045);
  final border = text.withValues(alpha: .14);
  final button = ButtonStyle(
    foregroundColor: WidgetStateProperty.resolveWith(
      (states) => text.withValues(
        alpha: states.contains(WidgetState.disabled) ? .35 : 1,
      ),
    ),
    overlayColor: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.pressed)
          ? text.withValues(alpha: .08)
          : feedback,
    ),
    side: WidgetStateProperty.resolveWith(
      (states) => BorderSide(
        color: states.contains(WidgetState.focused)
            ? text.withValues(alpha: .5)
            : border,
      ),
    ),
    shape: WidgetStatePropertyAll(
      RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
      ),
    ),
    padding: const WidgetStatePropertyAll(
      EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    ),
    minimumSize: const WidgetStatePropertyAll(Size(0, 34)),
    elevation: const WidgetStatePropertyAll(0),
    textStyle: WidgetStatePropertyAll(
      DefaultTextStyle.of(context).style.copyWith(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            letterSpacing: 0,
          ),
    ),
    splashFactory: NoSplash.splashFactory,
  );
  return base.copyWith(
    textTheme: base.textTheme.copyWith(
      bodyLarge: base.textTheme.bodyLarge?.copyWith(
        fontSize: 14,
        fontWeight: FontWeight.w400,
        letterSpacing: 0,
        height: 1.4,
        color: text,
      ),
      bodyMedium: base.textTheme.bodyMedium?.copyWith(
        fontSize: 14,
        letterSpacing: 0,
        height: 1.4,
        color: text,
      ),
      bodySmall: base.textTheme.bodySmall?.copyWith(
        fontSize: 12,
        letterSpacing: 0,
        height: 1.4,
        color: text.withValues(alpha: .56),
      ),
      titleLarge: base.textTheme.titleLarge?.copyWith(fontSize: 24),
      titleMedium: base.textTheme.titleMedium?.copyWith(fontSize: 16),
      titleSmall: base.textTheme.titleSmall?.copyWith(fontSize: 14),
      labelLarge: base.textTheme.labelLarge?.copyWith(
        fontSize: 12,
        fontWeight: FontWeight.w500,
        letterSpacing: 0,
      ),
    ),
    canvasColor: surface,
    hoverColor: feedback,
    focusColor: text.withValues(alpha: .07),
    highlightColor: Colors.transparent,
    splashColor: Colors.transparent,
    splashFactory: NoSplash.splashFactory,
    colorScheme: base.colorScheme.copyWith(
      primary: text,
      onPrimary: surface,
      primaryContainer: feedback,
      onPrimaryContainer: text,
      secondary: text,
      onSecondary: surface,
      secondaryContainer: feedback,
      onSecondaryContainer: text,
      surface: surface,
      onSurface: text,
      surfaceTint: Colors.transparent,
      outline: border,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: button.copyWith(
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? modelAccent.withValues(alpha: .38)
              : modelAccent,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => Colors.white.withValues(
            alpha: states.contains(WidgetState.disabled) ? .78 : 1,
          ),
        ),
        overlayColor: const WidgetStatePropertyAll(Color(0x1FFFFFFF)),
        side: const WidgetStatePropertyAll(BorderSide.none),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(style: button),
    textButtonTheme: TextButtonThemeData(
      style: button.copyWith(
        side: const WidgetStatePropertyAll(BorderSide.none),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        foregroundColor:
            WidgetStatePropertyAll(appTheme.iconColorScheme.secondary),
        overlayColor: WidgetStatePropertyAll(feedback),
        splashFactory: NoSplash.splashFactory,
      ),
    ),
    switchTheme: SwitchThemeData(
      overlayColor: WidgetStatePropertyAll(feedback),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? modelAccent
            : text.withValues(alpha: .1),
      ),
      thumbColor: WidgetStatePropertyAll(surface),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: text,
      selectionColor: text.withValues(alpha: .14),
      selectionHandleColor: text,
    ),
  );
}

IconData knowledgeModelIcon(KnowledgeModelType? type) => switch (type) {
      null => Symbols.grid_view,
      KnowledgeModelType.chat => Symbols.chat_bubble,
      KnowledgeModelType.embedding => Symbols.scatter_plot,
      KnowledgeModelType.rerank => Symbols.filter_alt,
      KnowledgeModelType.vision => Symbols.image,
      KnowledgeModelType.speech => Symbols.volume_up,
    };
String modelError(Object error, {bool deleting = false}) => switch (error) {
      KnowledgeBaseException(status: 400 || 409) when deleting =>
        '模型仍被知识库、智能体或记忆使用，请先解除绑定后再删除。',
      KnowledgeBaseException(status: 401) => '请登录云端账号后管理知识库模型。',
      KnowledgeBaseException(status: 403) => '你没有此模型或知识库的管理权限，请刷新后重试。',
      KnowledgeBaseException(status: 409) =>
        '配置冲突：已有文档的知识库不能切换向量模型；已保存的向量定义请另建模型。后台同步期间请稍后重试。',
      KnowledgeBaseException(status: 400) => '模型配置无效，请检查服务端可访问的地址、厂商要求和模型参数。',
      KnowledgeBaseException(status: 404) => '当前服务尚不支持模型管理，请更新 Cloud 服务后重试。',
      _ => '模型服务暂时不可用，请稍后重试。',
    };

Widget modelHeading(BuildContext context, String text) => Text(
      text,
      style: TextStyle(
        fontSize: Theme.of(context).textTheme.titleLarge?.fontSize ?? 24,
        fontWeight: FontWeight.w600,
        height: 1.35,
        letterSpacing: 0,
        color: AppFlowyTheme.of(context).textColorScheme.primary,
      ),
    );

class KnowledgeProviderIcon extends StatelessWidget {
  const KnowledgeProviderIcon({super.key, this.provider, this.size = 20});
  final KnowledgeModelProvider? provider;
  final double size;
  @override
  Widget build(BuildContext context) {
    final value = provider?.icon ?? '';
    if (value.startsWith('data:image/svg+xml;base64,')) {
      return FlowySvg.string(
        utf8.decode(base64Decode(value.split(',').last)),
        size: Size.square(size),
        blendMode: null,
      );
    }
    return Icon(
      Icons.code,
      size: size,
      color: AppFlowyTheme.of(context).iconColorScheme.secondary,
    );
  }
}

class KnowledgeModelFilters extends StatelessWidget {
  const KnowledgeModelFilters({
    super.key,
    required this.selected,
    required this.models,
    required this.onSelected,
  });

  final KnowledgeModelType? selected;
  final List<KnowledgeModel> models;
  final ValueChanged<KnowledgeModelType?> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final compact = MediaQuery.sizeOf(context).width < 480;
    final selectedBackground = dark
        ? theme.surfaceContainerColorScheme.layer01
        : const Color(0xFFF4F3F3);
    final selectedColor =
        dark ? theme.textColorScheme.primary : const Color(0xFF333333);
    final unselectedColor =
        dark ? theme.textColorScheme.secondary : const Color(0xFF666666);
    final style = TextButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      minimumSize: const Size(0, 32),
      tapTargetSize: compact
          ? MaterialTapTargetSize.padded
          : MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.standard,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
      textStyle: DefaultTextStyle.of(context).style.copyWith(
            fontSize: compact ? 14 : 16,
            fontWeight: FontWeight.w400,
            height: 22 / 16,
          ),
    );

    return Wrap(
      spacing: compact ? 12 : 24,
      runSpacing: 8,
      children: [
        for (final type in [null, ...KnowledgeModelType.values])
          Semantics(
            selected: type == selected,
            child: TextButton(
              onPressed: () => onSelected(type),
              style: style.copyWith(
                foregroundColor: WidgetStatePropertyAll(
                  type == selected ? selectedColor : unselectedColor,
                ),
                backgroundColor: WidgetStatePropertyAll(
                  type == selected ? selectedBackground : Colors.transparent,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    knowledgeModelIcon(type),
                    size: compact ? 16 : 20,
                    weight: 350,
                    color: type == selected ? modelAccent : unselectedColor,
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      '${type?.label ?? '全部'} (${type == null ? models.length : models.where((model) => model.type == type).length})',
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class KnowledgeModelTypes extends StatelessWidget {
  const KnowledgeModelTypes({
    super.key,
    required this.selected,
    required this.onSelected,
    this.models,
    this.allowAll = true,
    this.enabled = true,
    this.spread = false,
  });
  final KnowledgeModelType? selected;
  final ValueChanged<KnowledgeModelType?> onSelected;
  final List<KnowledgeModel>? models;
  final bool allowAll;
  final bool enabled;
  final bool spread;
  @override
  Widget build(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) => SizedBox(
        width: spread && constraints.maxWidth >= 850
            ? constraints.maxWidth - 80
            : constraints.maxWidth,
        child: Wrap(
          alignment: spread && constraints.maxWidth >= 850
              ? WrapAlignment.spaceBetween
              : WrapAlignment.start,
          spacing: 4,
          runSpacing: 4,
          children: [
            for (final type in <KnowledgeModelType?>[
              if (allowAll) null,
              ...KnowledgeModelType.values,
            ])
              Semantics(
                selected: type == selected,
                child: TextButton.icon(
                  onPressed: enabled ? () => onSelected(type) : null,
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 4,
                    ),
                    backgroundColor: type == selected
                        ? theme.textColorScheme.primary.withValues(alpha: .035)
                        : Colors.transparent,
                    foregroundColor: spread
                        ? theme.textColorScheme.primary.withValues(alpha: .68)
                        : theme.textColorScheme.secondary,
                    textStyle: DefaultTextStyle.of(context).style,
                    minimumSize: const Size(0, 26),
                    tapTargetSize: MediaQuery.sizeOf(context).width >= 480
                        ? MaterialTapTargetSize.shrinkWrap
                        : MaterialTapTargetSize.padded,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  icon: Icon(
                    knowledgeModelIcon(type),
                    size: 16,
                    weight: 350,
                    color: type == selected
                        ? modelAccent
                        : spread
                            ? theme.textColorScheme.primary
                                .withValues(alpha: .5)
                            : theme.iconColorScheme.secondary,
                  ),
                  label: Text(
                    '${type?.label ?? '全部'}${models == null ? '' : ' (${models!.where((m) => type == null || m.type == type).length})'}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      letterSpacing: 0,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

BoxDecoration modelSurface(BuildContext context, {double radius = 12}) {
  final theme = AppFlowyTheme.of(context);
  final dark = Theme.of(context).brightness == Brightness.dark;
  return BoxDecoration(
    color: theme.backgroundColorScheme.primary,
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(
      color: theme.textColorScheme.primary.withValues(alpha: dark ? .09 : .045),
    ),
    boxShadow: [
      BoxShadow(
        color: Colors.black.withValues(alpha: dark ? .16 : .032),
        blurRadius: 10,
        offset: const Offset(0, 3),
      ),
      BoxShadow(
        color: Colors.black.withValues(alpha: dark ? .08 : .025),
        blurRadius: 3,
        offset: const Offset(0, 1),
      ),
    ],
  );
}

EdgeInsets modelPagePadding(BuildContext context) => EdgeInsets.fromLTRB(
      MediaQuery.sizeOf(context).width < 480 ? 16 : 28,
      24,
      MediaQuery.sizeOf(context).width < 480 ? 16 : 28,
      24,
    );

// Field styling follows the model settings design: 0.5px #E9E9E9 inner border
// and a single soft shadow, while dark mode derives the border from the text.
Color modelFieldBorder(BuildContext context) {
  final theme = AppFlowyTheme.of(context);
  return Theme.of(context).brightness == Brightness.dark
      ? theme.textColorScheme.primary.withValues(alpha: .12)
      : const Color(0xFFE9E9E9);
}

/// The design asks for 0.5pt, which only survives at 2x. On 1x screens a half
/// pixel border antialiases to near-white, so it needs a full pixel to stay
/// visible at the same visual weight.
double modelFieldBorderWidth(BuildContext context) =>
    MediaQuery.devicePixelRatioOf(context) >= 2 ? .5 : 1;

BoxDecoration modelFieldSurface(BuildContext context) => BoxDecoration(
      color: AppFlowyTheme.of(context).backgroundColorScheme.primary,
      borderRadius: BorderRadius.circular(10),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(
            alpha: Theme.of(context).brightness == Brightness.dark ? .18 : .05,
          ),
          blurRadius: 10,
          offset: const Offset(0, 2),
        ),
      ],
    );

InputDecoration modelInputDecoration(
  BuildContext context, {
  String? hint,
  Widget? suffix,
}) =>
    InputDecoration(
      hintText: hint,
      hintStyle: Theme.of(context).textTheme.bodySmall?.copyWith(
            fontSize: 12,
            color: AppFlowyTheme.of(context)
                .textColorScheme
                .primary
                .withValues(alpha: .48),
          ),
      suffixIcon: suffix,
      suffixIconConstraints: const BoxConstraints(minWidth: 36, minHeight: 34),
      isDense: true,
      filled: true,
      hoverColor: AppFlowyTheme.of(context)
          .textColorScheme
          .primary
          .withValues(alpha: .025),
      focusColor: Colors.transparent,
      fillColor: AppFlowyTheme.of(context).backgroundColorScheme.primary,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(
          color: modelFieldBorder(context),
          width: modelFieldBorderWidth(context),
        ),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(
          color: modelFieldBorder(context),
          width: modelFieldBorderWidth(context),
        ),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(
          color: AppFlowyTheme.of(context)
              .textColorScheme
              .primary
              .withValues(alpha: .45),
        ),
      ),
    );

Widget modelField(
  BuildContext context,
  String label,
  Widget input, {
  String? hint,
}) =>
    Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 5,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize:
                      Theme.of(context).textTheme.bodyMedium?.fontSize ?? 13,
                  fontWeight: FontWeight.w600,
                  height: 1.4,
                  letterSpacing: 0,
                  color: AppFlowyTheme.of(context).textColorScheme.primary,
                ),
              ),
              if (hint != null)
                Text(
                  hint,
                  style: TextStyle(
                    fontSize:
                        Theme.of(context).textTheme.bodySmall?.fontSize ?? 12,
                    height: 1.5,
                    color: AppFlowyTheme.of(context)
                        .textColorScheme
                        .primary
                        .withValues(alpha: .52),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          DecoratedBox(
            decoration: modelFieldSurface(context),
            child: input,
          ),
        ],
      ),
    );

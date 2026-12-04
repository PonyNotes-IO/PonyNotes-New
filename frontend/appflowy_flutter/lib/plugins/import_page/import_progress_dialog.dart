import 'dart:math' as math;

import 'package:flowy_infra/theme_extension.dart';
import 'package:flutter/material.dart';

typedef ImportProgressAction = ({String label, VoidCallback? onPressed});

/// Shared layout for imports with live progress and a result.
class ImportProgressDialog extends StatelessWidget {
  const ImportProgressDialog({
    required this.title,
    required this.subtitle,
    required this.progressLabel,
    required this.processing,
    this.percent,
    this.status,
    this.details,
    this.primary,
    this.secondary,
    super.key,
  });

  final String title;
  final Widget subtitle;
  final InlineSpan? status;
  final String progressLabel;
  final bool processing;
  final int? percent;
  final Widget? details;
  final ImportProgressAction? primary;
  final ImportProgressAction? secondary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final desktop = theme.platform != TargetPlatform.android &&
        theme.platform != TargetPlatform.iOS;
    final border = colors.onSurface.withValues(alpha: isDark ? 0.15 : 0.07);
    final buttonBorder =
        colors.onSurface.withValues(alpha: isDark ? 0.22 : 0.16);
    final accent = isDark ? const Color(0xFFFF9A7A) : const Color(0xFFC93D18);
    final secondaryText = theme.textTheme.bodySmall?.copyWith(
      fontSize: 12,
      height: 1.4,
      color: theme.extension<AFThemeExtension>()?.secondaryTextColor ??
          colors.onSurfaceVariant,
    );
    Widget actionButton(
      ImportProgressAction action, {
      bool accentAction = false,
    }) =>
        OutlinedButton(
          onPressed: action.onPressed,
          style: OutlinedButton.styleFrom(
            foregroundColor: accentAction ? accent : colors.onSurface,
            minimumSize: const Size(88, 32),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            visualDensity: VisualDensity.standard,
            tapTargetSize: desktop
                ? MaterialTapTargetSize.shrinkWrap
                : MaterialTapTargetSize.padded,
            textStyle: theme.textTheme.labelMedium?.copyWith(
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ).copyWith(
            side: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.focused)) {
                return BorderSide(color: accent, width: 2);
              }
              return BorderSide(
                color: accentAction
                    ? accent.withValues(alpha: 0.55)
                    : buttonBorder,
              );
            }),
          ),
          child: Text(action.label),
        );
    final status = this.status;
    final primary = this.primary;
    final secondary = this.secondary;

    return Dialog(
      backgroundColor: isDark ? const Color(0xFF202020) : colors.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      constraints: const BoxConstraints(maxWidth: 600),
      alignment: desktop ? const Alignment(0, -0.42) : Alignment.center,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(color: border),
      ),
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(22, 22, 22, processing ? 21 : 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              liveRegion: true,
              child: Text(
                title,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontSize: 16,
                  height: 1.4,
                  fontWeight: FontWeight.w600,
                  color: colors.onSurface,
                ),
              ),
            ),
            const SizedBox(height: 4),
            DefaultTextStyle.merge(style: secondaryText, child: subtitle),
            const SizedBox(height: 22),
            if (processing) ...[
              _ImportProgressBar(
                label: progressLabel,
                percent: percent,
                borderColor: border,
              ),
              const SizedBox(height: 22),
            ],
            if (status != null)
              ConstrainedBox(
                constraints: BoxConstraints(minHeight: processing ? 38 : 0),
                child: Text.rich(
                  status,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    height: 1.35,
                    color: colors.onSurface,
                  ),
                  maxLines: processing ? 2 : null,
                  overflow: processing ? TextOverflow.ellipsis : null,
                ),
              ),
            if (details case final details?) details,
            if (primary != null) ...[
              SizedBox(height: processing ? 27 : 25),
              OverflowBar(
                alignment: MainAxisAlignment.end,
                overflowAlignment: OverflowBarAlignment.end,
                spacing: 14,
                overflowSpacing: 8,
                children: [
                  if (secondary != null)
                    actionButton(secondary, accentAction: true),
                  actionButton(primary),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ImportProgressBar extends StatelessWidget {
  const _ImportProgressBar({
    required this.label,
    required this.percent,
    required this.borderColor,
  });

  final String label;
  final int? percent;
  final Color borderColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final target = percent;
    const gradient = LinearGradient(
      // The design uses CSS 243°, measured from up.
      transform: GradientRotation(153 * math.pi / 180),
      colors: [Color(0xFFFF3800), Color(0xFFFF009F)],
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 26),
      decoration: BoxDecoration(
        border: Border.all(color: borderColor),
        borderRadius: BorderRadius.circular(14),
      ),
      child: target == null
          ? Semantics(
              label: label,
              excludeSemantics: true,
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  shape: const StadiumBorder(),
                  color: borderColor,
                ),
                child: ShaderMask(
                  blendMode: BlendMode.srcIn,
                  shaderCallback: gradient.createShader,
                  child: LinearProgressIndicator(
                    minHeight: 8,
                    borderRadius: BorderRadius.circular(4),
                    color: Colors.white,
                    backgroundColor: Colors.transparent,
                    value: reduceMotion ? 0.2 : null,
                  ),
                ),
              ),
            )
          : TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: target.toDouble()),
              duration: reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 250),
              curve: Curves.easeOut,
              builder: (context, displayed, _) {
                final value = '${displayed.floor()}%';
                return Semantics(
                  label: label,
                  value: value,
                  excludeSemantics: true,
                  child: Row(
                    children: [
                      Expanded(
                        child: Container(
                          height: 8,
                          alignment: AlignmentDirectional.centerStart,
                          decoration: ShapeDecoration(
                            shape: const StadiumBorder(),
                            color: borderColor,
                          ),
                          child: FractionallySizedBox(
                            widthFactor: displayed / 100,
                            heightFactor: 1,
                            child: const DecoratedBox(
                              decoration: ShapeDecoration(
                                shape: StadiumBorder(),
                                gradient: gradient,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        value,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: theme.colorScheme.onSurface,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }
}

class ImportResultMetrics extends StatelessWidget {
  const ImportResultMetrics({required this.metrics, super.key});

  final List<(String, int)> metrics;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final borderColor = colors.onSurface.withValues(
      alpha: theme.brightness == Brightness.dark ? 0.15 : 0.05,
    );
    final labelStyle = theme.textTheme.bodySmall?.copyWith(
      color: theme.extension<AFThemeExtension>()?.secondaryTextColor ??
          colors.onSurfaceVariant,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 14.0;
        final width = constraints.maxWidth;
        final scaledWidth =
            width / (MediaQuery.textScalerOf(context).scale(14) / 14);
        final columns = (scaledWidth >= 520
                ? 4
                : scaledWidth >= 390
                    ? 3
                    : scaledWidth >= 170
                        ? 2
                        : 1)
            .clamp(1, metrics.length);
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final (label, value) in metrics)
              SizedBox(
                width: (width - gap * (columns - 1)) / columns,
                child: Semantics(
                  container: true,
                  label: '$label: $value',
                  excludeSemantics: true,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 118),
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      border: Border.all(color: borderColor),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          value.toString(),
                          style: theme.textTheme.headlineSmall?.copyWith(
                            color: theme.colorScheme.onSurface,
                            fontSize: 24,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          label,
                          style: labelStyle?.copyWith(fontSize: 12),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

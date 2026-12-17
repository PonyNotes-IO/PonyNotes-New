import 'package:flowy_svg/flowy_svg.dart';
import 'package:flutter/material.dart';

import '../application/agent_definition.dart';

class AgentPickerAvatar extends StatelessWidget {
  const AgentPickerAvatar(this.agent, {super.key, this.detail = false});

  final AgentDefinition agent;
  final bool detail;

  // AgentAvatar.vue hashes the full UTF-16 name into this palette.
  static const _gradients = [
    [Color(0xFF667EEA), Color(0xFF764BA2)],
    [Color(0xFF4FACFE), Color(0xFF00F2FE)],
    [Color(0xFF43E97B), Color(0xFF38F9D7)],
    [Color(0xFF11998E), Color(0xFF38EF7D)],
    [Color(0xFF5EE7DF), Color(0xFFB490CA)],
    [Color(0xFF48C6EF), Color(0xFF6F86D6)],
    [Color(0xFFA8EDEA), Color(0xFFFED6E3)],
    [Color(0xFF667DB6), Color(0xFF0082C8)],
    [Color(0xFF36D1DC), Color(0xFF5B86E5)],
    [Color(0xFF56AB2F), Color(0xFFA8E063)],
    [Color(0xFF614385), Color(0xFF516395)],
    [Color(0xFF02AAB0), Color(0xFF00CDAC)],
    [Color(0xFF6A82FB), Color(0xFFFC5C7D)],
    [Color(0xFF834D9B), Color(0xFFD04ED6)],
    [Color(0xFF4776E6), Color(0xFF8E54E9)],
    [Color(0xFF00B09B), Color(0xFF96C93D)],
  ];

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final modeIcon = agent.isBuiltin &&
        (agent.id == AgentDefinition.quick.id ||
            agent.id == AgentDefinition.smartReasoning.id);
    final avatar = agent.avatar;
    final showAvatar =
        avatar != null && avatar.isNotEmpty && (agent.isBuiltin || detail);
    final size = detail && (modeIcon || showAvatar) ? 28.0 : 22.0;
    Color? background;
    Gradient? gradient;
    late Widget glyph;
    if (modeIcon || (agent.isBuiltin && !showAvatar && !detail)) {
      final smart = modeIcon && agent.smart;
      background = smart
          ? const Color(0x1A7C4DFF)
          : dark
              ? const Color(0x2006B04D)
              : const Color(0xFFE9F8EC);
      final ink = smart
          ? (dark ? const Color(0xFF038626) : const Color(0xFF07C05F))
          : (dark ? const Color(0xFF049B38) : const Color(0xFF06B04D));
      final icon = modeIcon ? (smart ? 'control-platform' : 'chat') : 'app';
      glyph = SvgPicture.asset(
        'assets/images/icons/weknora-$icon.svg',
        width: detail ? 14 : 13,
        height: detail ? 14 : 13,
        colorFilter: ColorFilter.mode(ink, BlendMode.srcIn),
      );
    } else if (showAvatar) {
      background = dark ? const Color(0xFF383838) : const Color(0xFFF3F3F3);
      glyph = Text(
        avatar,
        maxLines: 1,
        style: TextStyle(
          height: 1,
          fontSize: detail ? 18 : 14,
          fontFamily: 'Segoe UI Emoji',
          fontFamilyFallback: const [
            'Apple Color Emoji',
            'Noto Color Emoji',
          ],
        ),
      );
    } else {
      var hash = 0;
      for (final unit in agent.name.codeUnits) {
        hash = (31 * hash + unit).toSigned(32);
      }
      final colors = _gradients[hash.abs() % _gradients.length];
      gradient = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: colors,
      );
      final name = agent.name.trim();
      final first = name.isEmpty ? '?' : name.characters.first;
      glyph = Text(
        RegExp(r'^[a-z]$').hasMatch(first) ? first.toUpperCase() : first,
        maxLines: 1,
        style: const TextStyle(
          fontSize: 11,
          height: 1,
          fontWeight: FontWeight.w600,
          color: Colors.white,
        ),
      );
    }
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: background,
          gradient: gradient,
          borderRadius: BorderRadius.circular(5),
        ),
        child: FittedBox(fit: BoxFit.scaleDown, child: glyph),
      ),
    );
  }
}

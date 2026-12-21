import 'dart:io' show Platform;

import 'package:appflowy/core/frameless_window.dart';
import 'package:appflowy/generated/flowy_svgs.g.dart';
import 'package:appflowy/workspace/application/home/home_setting_bloc.dart';
import 'package:appflowy/workspace/application/menu/sidebar_sections_bloc.dart';
import 'package:appflowy/workspace/presentation/home/home_sizes.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/shared/sidebar_entry_style.dart';
import 'package:flowy_infra_ui/style_widget/hover.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:universal_platform/universal_platform.dart';

/// Sidebar top menu is the top bar of the sidebar.
///
/// in the top menu, we have:
///   - appflowy icon (Windows or Linux)
///   - close / expand sidebar button
class SidebarTopMenu extends StatelessWidget {
  const SidebarTopMenu({
    super.key,
    required this.isSidebarOnHover,
  });

  final ValueNotifier<bool> isSidebarOnHover;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<SidebarSectionsBloc, SidebarSectionsState>(
      builder: (context, _) => SizedBox(
        height: !UniversalPlatform.isWindows ? HomeSizes.topBarHeight - 15 : 45,
        child: MoveWindowDetector(
          child: Row(
            children: [
              // _buildLogoIcon(context),
              const Spacer(),
              _buildCollapseMenuButton(context),
            ],
          ),
        ),
      ),
    );
  }

  // Widget _buildLogoIcon(BuildContext context) {
  //   // hide logo on Windows (we show native traffic light buttons on macOS)
  //   if (Platform.isWindows) {
  //     return const SizedBox.shrink();
  //   }
  //
  //   final svgData = Theme.of(context).brightness == Brightness.dark
  //       ? FlowySvgs.app_logo_with_text_dark_xl
  //       : FlowySvgs.app_logo_with_text_light_xl;
  //
  //   return Padding(
  //     padding: const EdgeInsets.only(top: 12.0, left: 8),
  //     child: FlowySvg(
  //       svgData,
  //       size: const Size(92, 17),
  //       blendMode: null,
  //     ),
  //   );
  // }

  Widget _buildCollapseMenuButton(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: isSidebarOnHover,
      builder: (_, value, ___) => Opacity(
        opacity: value ? 1 : 0,
        child: Padding(
          padding: const EdgeInsets.only(top: 6.0, right: 6.0),
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (_) => _collapseSidebarOnly(context),
            child: FlowyHover(
              child: SizedBox(
                width: 24,
                height: 24,
                child: FlowySvg(
                  Platform.isMacOS
                      ? FlowySvgs.sidebar_toggle_macos_m
                      : FlowySvgs.double_back_arrow_m,
                  color: sidebarIconColor(context),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _collapseSidebarOnly(BuildContext context) {
    // 只收起左侧边栏，不进入应用内全屏（全屏由右上角按钮单独控制）。
    // 此前误调 collapseMenuAndEnterFullWindow 会强制进全屏、隐藏中间栏文档列表，
    // 与“收侧栏后保留中间栏 + 避让 macOS 红绿灯”的设计冲突，故改回只收侧栏。
    context.read<HomeSettingBloc>().collapseMenu();
  }
}

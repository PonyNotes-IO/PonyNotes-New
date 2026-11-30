import 'package:appflowy/generated/flowy_svgs.g.dart';
import 'package:appflowy/workspace/presentation/home/home_sizes.dart';
import 'package:flowy_infra_ui/flowy_infra_ui.dart';
import 'package:flutter/material.dart';

@visibleForTesting
const Key mobileCreateNewPageButtonKey = Key('mobileCreateNewPageButtonKey');

class MobileSectionFolderHeader extends StatelessWidget {
  const MobileSectionFolderHeader({
    super.key,
    required this.title,
    required this.onPressed,
    required this.onAdded,
    required this.isExpanded,
  });

  final String title;
  final VoidCallback onPressed;
  final VoidCallback onAdded;
  final bool isExpanded;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const HSpace(HomeSpaceViewSizes.mHorizontalPadding),
        Expanded(
          child: FlowyButton(
            text: FlowyText.medium(
              title,
              fontSize: 16.0,
            ),
            margin: const EdgeInsets.symmetric(vertical: 8, horizontal: 2.0),
            expandText: false,
            iconPadding: 2,
            mainAxisAlignment: MainAxisAlignment.start,
            rightIcon: AnimatedRotation(
              duration: const Duration(milliseconds: 200),
              turns: isExpanded ? 0 : -0.25,
              child: const FlowySvg(
                FlowySvgs.m_spaces_expand_s,
              ),
            ),
            onTap: onPressed,
          ),
        ),
        GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: onAdded,
          child: Container(
            // expand the touch area
            margin: const EdgeInsets.symmetric(
              horizontal: HomeSpaceViewSizes.mHorizontalPadding,
              vertical: 8.0,
            ),
            child: const FlowySvg(
              FlowySvgs.m_space_add_s,
            ),
          ),
        ),
      ],
    );
  }
}

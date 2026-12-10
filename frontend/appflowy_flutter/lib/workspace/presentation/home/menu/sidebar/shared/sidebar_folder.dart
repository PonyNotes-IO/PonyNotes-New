import 'package:appflowy/workspace/presentation/home/menu/sidebar/shared/sidebar_agents.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/shared/sidebar_note_graph_button.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/shared/sidebar_artifacts_button.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/shared/sidebar_automation_button.dart';
import 'package:appflowy/features/workspace/logic/workspace_bloc.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/shared/sidebar_knowledge_graph_button.dart';
import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:appflowy/workspace/application/sidebar/folder/folder_bloc.dart';
import 'package:appflowy/workspace/application/view/view_ext.dart';
import 'package:appflowy/workspace/presentation/home/menu/menu_shared_state.dart';
import 'package:appflowy/workspace/application/sidebar/space/space_bloc.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/folder/_section_folder.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/shared/sidebar_ai_button.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/shared/sidebar_calendar_button.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/shared/sidebar_entry_style.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/shared/sidebar_home_button.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/shared/sidebar_settings_button.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/shared/sidebar_favorite_button.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/shared/sidebar_share_button.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/shared/sidebar_knowledge_base_button.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/shared/sidebar_file_library_button.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/shared/sidebar_trash_item.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-user/protobuf.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flowy_infra_ui/flowy_infra_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

class SidebarFolder extends StatelessWidget {
  const SidebarFolder({
    super.key,
    this.isHoverEnabled = true,
    required this.userProfile,
  });

  final bool isHoverEnabled;
  final UserProfilePB userProfile;

  @override
  Widget build(BuildContext context) {
    // debug log removed
    return ValueListenableBuilder(
      valueListenable: getIt<MenuSharedState>().notifier,
      builder: (context, value, child) {
        // debug log removed
        return Column(
          children: [
            const VSpace(sidebarEntryGroupTopGap),
            // home button
            const SidebarHomeButton(),
            // AI button
            const VSpace(sidebarPrimaryEntryGap),
            const SidebarAiButton(),
            // calendar button
            const VSpace(sidebarPrimaryEntryGap),
            const SidebarCalendarButton(),
            const VSpace(sidebarPrimaryEntryGap),
            const SidebarAutomationButton(),
            const VSpace(sidebarPrimaryEntryGap),
            const SidebarKnowledgeGraphButton(),
            const VSpace(sidebarPrimaryEntryGap),
            const SidebarNoteGraphButton(),
            // favorite
            const VSpace(sidebarPrimaryEntryGap),
            const SidebarFavoriteButton(),
            BlocBuilder<SpaceBloc, SpaceState>(
              builder: (context, state) {
                // 是否协作工作区
                final isCollaborativeWorkspace =
                    context.read<UserWorkspaceBloc>().state.isCollabWorkspaceOn;

                // Keep spaces from SpaceBloc, including locally pending spaces.
                final spaceBloc = context.read<SpaceBloc>();
                final privateSpaces = spaceBloc.privateSpaces;
                final publicSpaces = spaceBloc.publicSpaces;

                return Column(
                  children: [
                    if (isCollaborativeWorkspace ||
                        privateSpaces.isNotEmpty) ...[
                      PrivateSectionFolder(spaces: privateSpaces),
                      const VSpace(sidebarPrimaryEntryGap),
                    ],
                    if (isCollaborativeWorkspace)
                      PublicSectionFolder(views: publicSpaces)
                    else
                      PersonalSectionFolder(views: publicSpaces),
                  ],
                );
              },
            ),
            const VSpace(sidebarPrimaryEntryGap),
            // 共享
            const SidebarShareButton(),
            const VSpace(sidebarPrimaryEntryGap),
            const SidebarKnowledgeBaseButton(),
            const VSpace(sidebarPrimaryEntryGap),
            const SidebarAgents(),
            const VSpace(sidebarPrimaryEntryGap),
            const SidebarArtifactsButton(),
            // 模板
            // const VSpace(4.0),
            // const SidebarTemplateNewButton(),
            // NOTE: Trash and Settings moved to sidebar bottom area to keep them fixed.
          ],
        );
      },
    );
  }
}

class PrivateSectionFolder extends SectionFolder {
  PrivateSectionFolder({
    super.key,
    required List<ViewPB> spaces,
  }) : super(
          views: spaces.where((view) => view.isSpace).toList(),
          title: LocaleKeys.space_privateSpace.tr(),
          spaceType: FolderSpaceType.private,
          expandButtonTooltip: LocaleKeys.sideBar_clickToHidePrivate.tr(),
          addButtonTooltip: LocaleKeys.sideBar_addAPageToPrivate.tr(),
        );
}

class PublicSectionFolder extends SectionFolder {
  PublicSectionFolder({super.key, required super.views})
      : super(
          title: LocaleKeys.sideBar_workspace.tr(),
          spaceType: FolderSpaceType.public,
          expandButtonTooltip: LocaleKeys.sideBar_clickToHideWorkspace.tr(),
          addButtonTooltip: LocaleKeys.sideBar_addAPageToWorkspace.tr(),
        );
}

class PersonalSectionFolder extends SectionFolder {
  PersonalSectionFolder({super.key, required super.views})
      : super(
          title: LocaleKeys.space_mySpace.tr(),
          spaceType: FolderSpaceType.public,
          expandButtonTooltip: LocaleKeys.sideBar_clickToHidePersonal.tr(),
          addButtonTooltip: LocaleKeys.sideBar_addAPage.tr(),
        );
}

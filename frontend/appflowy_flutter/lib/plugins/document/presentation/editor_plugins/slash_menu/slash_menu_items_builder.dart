import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/backlinks/note_reference_slash_item.dart';
import 'package:appflowy/plugins/document/application/document_bloc.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/ai/operations/ai_writer_node_extension.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/plugins.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/protobuf.dart';
import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flowy_infra/platform_extension.dart';

import 'slash_menu_items/mobile_items.dart';
import 'slash_menu_items/slash_menu_items.dart';

/// Build slash menu items
///
Map<String?, List<SelectionMenuItem>> slashMenuItemsBuilder({
  DocumentBloc? documentBloc,
  EditorState? editorState,
  Node? node,
  ViewPB? view,
}) {
  final isInTable = node != null && node.parentTableCellNode != null;
  if (PlatformInfo.isMobile) {
    return {null: isInTable ? mobileItemsInTale : mobileItems};
  }

  final isEmpty = (editorState?.isEmptyForContinueWriting() ?? true) &&
      (view?.name.isEmpty ?? true);
  return {
    if (!isInTable)
      LocaleKeys.document_slashMenu_group_suggestions.tr(): [
        if (!isEmpty) continueWritingSlashMenuItem,
        aiWriterSlashMenuItem,
      ],
    LocaleKeys.document_slashMenu_group_basicBlocks.tr(): [
      paragraphSlashMenuItem,
      heading1SlashMenuItem,
      heading2SlashMenuItem,
      heading3SlashMenuItem,
      bulletedListSlashMenuItem,
      numberedListSlashMenuItem,
      todoListSlashMenuItem,
      toggleListSlashMenuItem,
      dividerSlashMenuItem,
      quoteSlashMenuItem,
      linkToPageSlashMenuItem,
      noteReferenceSlashItem,
      calloutSlashMenuItem,
      codeBlockSlashMenuItem,
      toggleHeading1SlashMenuItem,
      toggleHeading2SlashMenuItem,
      toggleHeading3SlashMenuItem,
    ],
    LocaleKeys.document_slashMenu_group_mediaBlocks.tr(): [
      imageSlashMenuItem,
      fileSlashMenuItem,
      videoFileSlashMenuItem,
      subPageSlashMenuItem,
    ],
    if (!isInTable)
      LocaleKeys.document_slashMenu_group_database.tr(): [
        tableSlashMenuItem,
        if (documentBloc != null) gridSlashMenuItem(documentBloc),
        photoGallerySlashMenuItem,
        if (documentBloc != null) kanbanSlashMenuItem(documentBloc),
        if (documentBloc != null) calendarSlashMenuItem(documentBloc),
        referencedGridSlashMenuItem,
        referencedKanbanSlashMenuItem,
        referencedCalendarSlashMenuItem,
      ],
    LocaleKeys.document_slashMenu_group_advancedBlocks.tr(): [
      if (!isInTable) ...[
        twoColumnsSlashMenuItem,
        threeColumnsSlashMenuItem,
        fourColumnsSlashMenuItem,
        outlineSlashMenuItem,
      ],
      mathEquationSlashMenuItem,
    ],
    LocaleKeys.document_slashMenu_group_inlineOptions.tr(): [
      emojiSlashMenuItem,
      dateOrReminderSlashMenuItem,
    ],
  };
}

import 'package:appflowy/workspace/application/view/expanded_views_cache.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:freezed_annotation/freezed_annotation.dart';

part 'folder_bloc.freezed.dart';

enum FolderSpaceType {
  favorite,
  private,
  public,
  unknown;

  ViewSectionPB get toViewSectionPB {
    switch (this) {
      case FolderSpaceType.private:
        return ViewSectionPB.Private;
      case FolderSpaceType.public:
        return ViewSectionPB.Public;
      case FolderSpaceType.favorite:
      case FolderSpaceType.unknown:
        throw UnimplementedError();
    }
  }
}

class FolderBloc extends Bloc<FolderEvent, FolderState> {
  FolderBloc({
    required FolderSpaceType type,
    String? workspaceId,
  }) : this._(
          type,
          workspaceId == null ? type.name : '$workspaceId.${type.name}',
        );

  FolderBloc._(FolderSpaceType type, String expansionKey)
      : super(
          FolderState(
            type: type,
            isExpanded: ExpandedViewsCache.instance.isExpanded(
              expansionKey,
              defaultValue: true,
            ),
          ),
        ) {
    final cache = ExpandedViewsCache.instance;
    on<FolderEvent>((event, emit) async {
      await cache.initialize();
      await event.map(
        initial: (e) async {
          emit(
            state.copyWith(
              isExpanded: cache.isExpanded(expansionKey, defaultValue: true),
            ),
          );
        },
        expandOrUnExpand: (e) async {
          final isExpanded = e.isExpanded ?? !state.isExpanded;
          emit(state.copyWith(isExpanded: isExpanded));
          await cache.setExpanded(expansionKey, isExpanded);
        },
      );
    });
  }
}

@freezed
class FolderEvent with _$FolderEvent {
  const factory FolderEvent.initial() = Initial;
  const factory FolderEvent.expandOrUnExpand({
    bool? isExpanded,
  }) = ExpandOrUnExpand;
}

@freezed
class FolderState with _$FolderState {
  const factory FolderState({
    required FolderSpaceType type,
    required bool isExpanded,
  }) = _FolderState;
}

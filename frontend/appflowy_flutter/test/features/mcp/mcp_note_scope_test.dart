import 'package:appflowy/features/mcp/application/mcp_tools.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/protobuf.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  ViewPB space(String id, int permission) => ViewPB(
        id: id,
        parentViewId: 'w',
        extra: '{"is_space":true,"space_permission":$permission}',
      );
  ViewPB page(String id, String parent) => ViewPB(id: id, parentViewId: parent);

  test('整理整个空间仅可从协作区和当前发言人的私有根向下遍历', () {
    final snapshot = [
      page('deep', 'b-note'),
      page('b-note', 'b'),
      page('a-note', 'a'),
      page('team-note', 'team'),
      space('a', 1),
      space('b', 1),
      space('team', 0),
      page('direct', 'w'),
      page('unclassified', 'w'),
      page('stale', 'missing-private-root'),
      page('cycle', 'cycle'),
      space('closed', 2),
      page('hidden', 'closed'),
      ViewPB(id: 'foreign', workspaceId: 'other', parentViewId: 'team'),
    ];
    Map<String, ViewPB> visible(Set<String> personal) =>
        McpTools.accessibleNoteViews(
          'w',
          snapshot,
          shared: {'team', 'closed', 'unclassified', 'b'},
          personal: personal,
        );
    expect(
      visible({'a', 'direct'}).keys,
      unorderedEquals(['team', 'team-note', 'a', 'a-note', 'direct']),
    );
    expect(
      visible({'b'}).keys,
      unorderedEquals(['team', 'team-note', 'b', 'b-note', 'deep']),
    );
    snapshot.firstWhere((v) => v.id == 'team-note').parentViewId = 'b';
    expect(visible({'a'}).containsKey('team-note'), isFalse);
  });
}

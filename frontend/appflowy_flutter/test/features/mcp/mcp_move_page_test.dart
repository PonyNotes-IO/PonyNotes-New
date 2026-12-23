import 'package:appflowy/features/mcp/application/mcp_tools.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  ViewPB parent(List<String> ids) => ViewPB(
        id: 'parent',
        childViews: ids.map((id) => ViewPB(id: id, parentViewId: 'parent')),
      );

  test('move_page confirms first position, not just the parent', () {
    final target = parent(['page', 'a']);
    expect(McpTools.movePagePositionMatches(target, 'page', null), isTrue);
    expect(McpTools.movePagePositionMatches(target, 'a', null), isFalse);
    expect(McpTools.movePagePositionMatches(target, 'missing', null), isFalse);
    target.childViews.add(ViewPB(id: 'page', parentViewId: 'parent'));
    expect(McpTools.movePagePositionMatches(target, 'page', null), isFalse);
  });

  test('move_page confirms adjacency and ignores stale foreign children', () {
    final target = parent(['a', 'b', 'page']);
    expect(McpTools.movePagePositionMatches(target, 'page', 'a'), isFalse);
    expect(McpTools.movePagePositionMatches(target, 'page', 'b'), isTrue);
    target.childViews[1].parentViewId = 'old';
    expect(McpTools.movePagePositionMatches(target, 'page', 'a'), isTrue);
    expect(McpTools.movePagePositionMatches(target, 'page', 'b'), isFalse);
  });
}

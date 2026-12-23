import 'dart:convert';
import 'dart:io';

import 'package:appflowy/plugins/whiteboard/application/whiteboard_tool_bridge.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _Controller extends Mock implements InAppWebViewController {}

void main() {
  const view = 'test-scene';
  late List<dynamic> scene;

  setUp(() {
    scene = [
      {'id': 'old', 'version': null},
      {'id': 'native', 'version': 7},
    ];
    final controller = _Controller();
    // Execute the actual WebView program in Node, with only the editor API
    // substituted. Keep the scene between calls, including deleted elements.
    late String mailbox;
    when(() => controller.evaluateJavascript(source: any(named: 'source')))
        .thenAnswer((invocation) async {
      final source = invocation.namedArguments[#source] as String;
      if (source.startsWith('JSON.stringify')) return mailbox;
      if (source.startsWith('try{delete')) return null;
      final result = await Process.run('node', [
        '-e',
        '''
let scene = ${jsonEncode(scene)};
const window = {__xmForceSave: () => { window.saved = true; }, excalidrawAPI:{
  getSceneElements: () => scene.filter(e => !e.isDeleted),
  getAppState: () => ({}),
  updateScene: update => { scene = update.elements; }
}};
$source
setImmediate(() => console.log(JSON.stringify({
  saved:window.saved, scene, box:Object.values(window.__xmAsyncBox)[0]
})));
''',
      ], stdoutEncoding: utf8);
      expect(result.exitCode, 0, reason: result.stderr.toString());
      final output = jsonDecode(result.stdout as String);
      if (output['saved'] == true) scene = output['scene'] as List;
      mailbox = jsonEncode(output['box']);
      return null;
    });
    WhiteboardToolBridge.register(view, controller);
    addTearDown(() => WhiteboardToolBridge.unregister(view, controller));
  });

  Future<Map<String, dynamic>> edit(Map<String, dynamic> operation) =>
      WhiteboardToolBridge.execute(view, {
        'action': 'edit',
        'operations': [operation],
      });

  Matcher failsWith(String code) => throwsA(
        isA<WhiteboardToolException>().having((e) => e.code, 'code', code),
      );

  test('legacy versions round-trip, stale edits cannot mutate the scene', () async {
    final read = await WhiteboardToolBridge.execute(view, {'action': 'read'});
    final version = read['elements'][0]['version'];
    expect(version, 0);
    expect(scene.first['version'], isNull);
    final update = <String, dynamic>{
      'action': 'update',
      'element_id': 'old',
      'expected_version': version,
      'properties': {'x': 32},
    };
    final updated = await edit(update);
    expect(updated['elements'][0]['version'], 1);
    expect(scene.first['x'], 32);
    await expectLater(edit(update), failsWith('conflict'));
    final reorder = <String, dynamic>{
      'action': 'reorder',
      'element_ids': ['native', 'old'],
      'expected_versions': {'old': 1, 'native': 7},
    };
    final ordered = await edit(reorder);
    expect(scene.first['id'], 'native');
    await expectLater(edit(reorder), failsWith('conflict'));
    final deleted = await edit({
      'action': 'delete',
      'element_id': 'old',
      'expected_version': ordered['elements'][1]['version'],
    });
    expect(deleted['elements'], [scene.first]);
    expect(scene.last['isDeleted'], isTrue);
  });

  test('added and imported elements receive usable versions', () async {
    final added = await edit({
      'action': 'add',
      'element': {'id': 'added'},
    });
    expect(added['elements'][2]['version'], 1);
    await WhiteboardToolBridge.execute(view, {
      'action': 'import',
      'scene': {
        'elements': [
          {'id': 'imported', 'version': null},
        ],
      },
    });
    expect(scene.last['version'], 1);
    await expectLater(edit({
      'action': 'update',
      'element_id': 'added',
      'expected_version': 1,
      'properties': {'version': 0},
    }), failsWith('invalid_params'));
  });

  test('unavailable whiteboard exports return a parameter error', () async {
    final caps = await WhiteboardToolBridge.execute(view, {'action': 'capabilities'});
    expect(caps['formats'], ['ponynotes']);
    for (final format in ['svg', 'png']) {
      await expectLater(
        WhiteboardToolBridge.execute(view, {'action': 'export', 'format': format}),
        failsWith('invalid_params'),
      );
    }
  });
}

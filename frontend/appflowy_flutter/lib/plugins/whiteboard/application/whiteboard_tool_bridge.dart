import 'dart:convert';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../presentation/webview_async_eval.dart';

/// 一条 JS 执行通道。鸿蒙没有 flutter_inappwebview，因此不能只保存
/// InAppWebViewController，需要把「执行 JS」抽象成函数。
class _EditorEntry {
  _EditorEntry(this.controller, this.evaluate);

  final InAppWebViewController? controller;
  final Future<Object?> Function(String source) evaluate;
}

class WhiteboardToolException implements Exception {
  const WhiteboardToolException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => message;
}
/// Registered by the live editor; edits use the same Excalidraw API and save
/// path as human actions instead of overwriting an independent scene snapshot.
class WhiteboardToolBridge {
  static final _editors = <String, _EditorEntry>{};
  static final _flushers = <String, Future<void> Function()>{};

  static void register(
    String view,
    InAppWebViewController controller, {
    Future<void> Function()? flush,
  }) {
    _editors[view] = _EditorEntry(
      controller,
      (source) => controller.evaluateJavascript(source: source),
    );
    if (flush != null) _flushers[view] = flush;
  }

  /// 适用于没有 InAppWebViewController 的平台（鸿蒙 webview_flutter）。
  static void registerEvaluator(
    String view,
    Future<Object?> Function(String source) evaluate, {
    Future<void> Function()? flush,
  }) {
    _editors[view] = _EditorEntry(null, evaluate);
    if (flush != null) _flushers[view] = flush;
  }

  static void unregister(String view, InAppWebViewController? controller) {
    final entry = _editors[view];
    if (entry == null) return;
    // 鸿蒙 evaluator 的 controller 为 null，调用方同样传 null 即可匹配。
    if (entry.controller == controller) {
      _editors.remove(view);
      _flushers.remove(view);
    }
  }

  static bool isOpen(String view) => _editors.containsKey(view);

  static Future<Map<String, dynamic>> execute(
    String view,
    Map<String, dynamic> request,
  ) async {

    final entry = _editors[view];
    if (entry == null) throw const WhiteboardToolException('precondition_failed', '请先打开白板以使用实时编辑与导出。');
    final result = await evaluateAsyncJavascriptWith(
      entry.evaluate,
      asyncBody: '''
const request = ${jsonEncode(request)};
const api = (typeof window.__xmGetExcalidrawAPI === 'function' && window.__xmGetExcalidrawAPI()) || window.excalidrawAPI || window._excalidrawAPI || window.__EXCALIDRAW_API__;
if (!api || typeof api.getSceneElements !== 'function') return {code:'precondition_failed',error:'编辑器尚未就绪'};
const svgExporter = window.exportToSvg || window.ExcalidrawLib?.exportToSvg;
const pngExporter = window.exportToBlob || window.ExcalidrawLib?.exportToBlob;
const canSave = typeof window.__xmForceSave === 'function' || ${_flushers.containsKey(view)};
if (request.action === 'capabilities' || request.action === 'export') {
  const formats = ['ponynotes'];
  if (typeof svgExporter === 'function') formats.push('svg');
  if (typeof pngExporter === 'function') formats.push('png');
  if (request.action === 'capabilities') return {open:true,save_available:canSave,formats};
  if (!formats.includes(request.format)) return {error:'当前白板仅支持导出：' + formats.join('、')};
}
if (['save','edit','import'].includes(request.action) && !canSave) return {code:'precondition_failed',error:'当前编辑器未连接可确认的保存路径'};
if (request.action === 'save') {
  if (typeof window.__xmForceSave === 'function') await window.__xmForceSave('mcp');
  return {saved:true};
}
// Legacy scenes use zero for missing versions in WhiteboardCollabAdapter.
const hasVersion = e => Number.isSafeInteger(e.version) && e.version >= 0;
const sceneElements = () => api.getSceneElements().map(e => hasVersion(e) ? e : {...e,version:0});
const changed = (e, patch) => ({...e, ...patch, version:e.version + 1,
  versionNonce:Math.floor(Math.random()*2147483647), updated:Date.now()});
const incomingElement = e => hasVersion(e) ? e : changed({...e,version:0});
let elements = sceneElements();
if (request.action === 'read') return {elements, appState:api.getAppState(), files:api.getFiles ? api.getFiles() : {}};
if (request.action === 'export') {
  const exported = {type:'excalidraw',version:2,elements,appState:api.getAppState(),files:api.getFiles ? api.getFiles() : {}};
  if (request.format === 'svg') {
    const svg=await svgExporter(exported);return {text:svg.outerHTML};
  }
  if (request.format === 'png') {
    const blob=await pngExporter({...exported,mimeType:'image/png'});
    const data=await new Promise((resolve,reject)=>{const reader=new FileReader();reader.onload=()=>resolve(reader.result);reader.onerror=reject;reader.readAsDataURL(blob);});
    return {base64:data.split(',')[1]};
  }
  return {json:JSON.stringify(exported)};
}
if(request.action === 'import') {
  const incoming=request.scene;
  if(!incoming || !Array.isArray(incoming.elements))return {error:'场景格式无效'};
  const ids=new Set(elements.map(e=>e.id));
  for (const element of incoming.elements) {
    if (typeof element?.id !== 'string' || !element.id || ids.has(element.id)) return {error:'导入元素ID缺失或冲突；请先调整场景ID再合并'};
    ids.add(element.id);
  }
  if(incoming.files && api.addFiles)api.addFiles(Object.values(incoming.files));
  api.updateScene({elements:[...elements,...incoming.elements.map(incomingElement)],commitToHistory:true});
  if(typeof window.__xmForceSave === 'function')await window.__xmForceSave('mcp-import');
  return {imported:incoming.elements.length};
}
if (request.action === 'edit') {
  const operations = request.operations || [];
  for (const operation of operations) {
    if(operation.action==='reorder') {
      const ids=operation.element_ids;
      const byId = new Map(elements.map(e => [e.id,e]));
      if (!Array.isArray(ids) || ids.length !== elements.length || new Set(ids).size !== elements.length || ids.some(id => !byId.has(id))) return {error:'排序须提供全部元素ID且不能重复'};
      if (elements.some(e => operation.expected_versions?.[e.id] !== e.version)) return {code:'conflict',error:'排序版本不匹配，请重新读取白板'};
      elements = ids.map((id,i) => id === elements[i].id ? elements[i] : changed(byId.get(id)));
      continue;
    }
    if (operation.action === 'add') {
      if (typeof operation.element?.id !== 'string' || !operation.element.id || elements.some(e=>e.id===operation.element.id)) return {error:'新增元素缺少唯一ID'};
      elements.push(incomingElement(operation.element));
    } else {
      if(!['update','delete'].includes(operation.action))return {error:'未知元素操作'};
      const index = elements.findIndex(e => e.id === operation.element_id);
      if (index < 0) return {code:'not_found',error:'元素不存在'};
      const current = elements[index];
      if (operation.expected_version !== current.version) return {code:'conflict',error:'元素版本已变化，请重新读取'};
      const patch = operation.action === 'delete' ? {isDeleted:true} : operation.properties;
      if (!patch || 'id' in patch || 'version' in patch || 'versionNonce' in patch) return {error:'不能覆盖元素身份或版本'};
      elements[index] = changed(current, patch);
    }
  }
  const state=request.view_state || {};
  const appState={...(typeof state.scrollX==='number'?{scrollX:state.scrollX}:{}),...(typeof state.scrollY==='number'?{scrollY:state.scrollY}:{}),...(typeof state.zoom==='number'?{zoom:{value:state.zoom}}:{})};
  api.updateScene({elements,appState,commitToHistory:true});
  if (typeof window.__xmForceSave === 'function') await window.__xmForceSave('mcp-edit');
  return {updated:true,elements:sceneElements()};
}
return {error:'未知白板动作'};
''',
      debugLabel: 'MCP-whiteboard',
    );
    if (result is! Map) {
      throw const WhiteboardToolException('unconfirmed', '白板调用未能确认结果，请重新读取。');
    }
    if (result['error'] != null) {
      throw WhiteboardToolException(
        result['code'] as String? ?? 'invalid_params',
        result['error'] as String,
      );
    }
    if (const ['save', 'edit', 'import'].contains(request['action'])) {
      final flush = _flushers[view];
      if (flush != null) await flush();
      result['persistence'] = 'submitted_to_editor_save_path';
    }
    return Map<String, dynamic>.from(result);
  }
}

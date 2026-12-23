# 小马笔记本地 MCP 接入与兼容性清单

- 日期：2026-10-21
- 适用版本：客户端 MCP 服务 `0.6.9`
- 端点：`http://127.0.0.1:27861/mcp`（固定端口，仅回环地址）

## 1. 鉴权

1. 客户端登录后打开 设置 →「AI 接入 (MCP)」。
2. 开启服务并生成 Token（明文只展示一次）。
3. Agent 每个请求携带 `Authorization: Bearer <MCP Token>`。
4. Token 绑定生成时的账号和后端环境；退出登录、切换账号、切换后端或撤销授权后立即失效。
5. Token 不放在 URL 查询参数中，也不会写入客户端日志。

## 2. 直接使用 Streamable HTTP 的 Agent

```json
{
  "mcpServers": {
    "ponynotes": {
      "type": "streamable-http",
      "url": "http://127.0.0.1:27861/mcp",
      "headers": { "Authorization": "Bearer <MCP Token>" }
    }
  }
}
```

设置页的 Token 弹窗可直接复制这段配置（含 Token）。

## 3. 只支持 stdio 的 Agent

桥接程序位于 `PonyNotes-New/frontend/tools/mcp_stdio_bridge/`，把 stdio 会话转发到本地 HTTP 端点，不重复实现工具。

```bash
cd PonyNotes-New/frontend/tools/mcp_stdio_bridge
dart pub get
PONYNOTES_MCP_TOKEN=<MCP Token> dart run bin/mcp_stdio_bridge.dart
```

Agent 配置：

```json
{
  "mcpServers": {
    "ponynotes": {
      "command": "dart",
      "args": [
        "run",
        "<PonyNotes-New>/frontend/tools/mcp_stdio_bridge/bin/mcp_stdio_bridge.dart"
      ],
      "env": {
        "PONYNOTES_MCP_URL": "http://127.0.0.1:27861/mcp",
        "PONYNOTES_MCP_TOKEN": "<MCP Token>"
      }
    }
  }
}
```

说明：

- 协议输出只写 stdout，诊断信息只写 stderr。
- 缺少 `PONYNOTES_MCP_TOKEN` 时以退出码 64 退出；连接失败以退出码 1 退出。
- 客户端未运行或服务未开启时，桥接程序会启动失败并输出原因。

已通过的自动化验证（`dart test`，4 项）：

- 代理暴露上游工具及 schema。
- 代理转发工具调用并返回结果。
- 错误 Token 被拒绝（HTTP 403）。
- 真实启动 `bin/mcp_stdio_bridge.dart` 子进程，通过 stdio 完成 initialize、tools/list、tools/call。

真实客户端验证（2026-10-21，Linux 客户端 + Claude Code）：

- HTTP 接入：工具发现 17 个，读取、创建、追加、块修改、重命名、删除/恢复页面均通过。
- stdio 桥接：对运行中的客户端启动桥接进程，完成 initialize、tools/list（17 个工具）和 `get_context` 调用。

> 上述实测覆盖的是当时的 17 个工具。2026-10-23 通过 Claude Code 在运行中的客户端对 27 个工具做过全量调用（含数据库读写、块移动、回收站与复制），基础读写全部通过；发现的三处问题已在 0.6.9 修复，详见实现计划的 0.6.9 一节。

## 4. 命令行冒烟检查

先开启服务并准备好 Token：

```bash
curl -s http://127.0.0.1:27861/mcp \
  -H 'Authorization: Bearer <MCP Token>' \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json, text/event-stream' \
  -d '{"jsonrpc":"2.0","id":1,"method":"tools/list","params":{}}'
```

不带 Token 时应返回 403；带正确 Token 时应返回当前已授权的工具。也可以在设置页点击「服务自检」，它会验证端点可达且鉴权生效。

### 工具发现与业务授权

外部 MCP 已启用的工具可直接执行，小马笔记不再逐次弹出授权确认。完全控制下的永久删除、修改会话权限等操作同样直接执行，请仅向可信客户端开放。关闭工具会立即阻止后续调用。系统文件选择、凭据输入、支付验证和内置「问 AI」的独立审批不受影响。

外部 MCP 与「问 AI」的工具开关独立。新业务需要单独授权，修改后重新连接并调用 `tools/list`，不要缓存固定数量或按名称猜测参数。云端资料库用 `cloud_library`，本机文件库只查列表可选 `library_files_read`。跨会话产物用 `read_agent_artifacts`。知识库问答、同步、日历分别有只读和修改权限。文件导出需要用户通过 `system_action` 选择目录，不能传本机路径。

同时允许一个业务的查询和管理时，共用能执行这些查询的管理工具，不重复声明只读入口。若仍超过 100 个工具，部分工具会按业务合并。合并后只在顶层传 `workspace_id`，再传一个子工具对象。例如查询 FAQ 列表，单独声明 `knowledge_faq_read` 时传 `{"workspace_id":"w","base_id":"b","action":"list"}`；发现的是 `knowledge_queries` 时传 `{"workspace_id":"w","knowledge_faq_read":{"base_id":"b","action":"list"}}`。权限仍按子工具校验。

- `read_calendar` 列表查询需传 `from` 和 `to`，单日填同一天；按 ID 获取详情只传 `schedule_id`。日程修改成功返回 `updated: true`。
- `site_publishing` 发布和查询返回 `url`，列表在 `data.items[].info.url`。发布后收到 `not_ready` 请先用 `get_publish_info` 查询 `request.value` 对应的页面，不要直接重复发布。
- `database_ai_action` 的 `fieldId` 是输出列，摘要用 `Summary`、翻译用 `Translate`，不能指定标题或其他源列。
- 手写笔记的 `layout` 为 `Handwriting`，正文请用 `handwriting_documents`。白板和 Agent 会话返回 `precondition_failed` 时，先打开对应编辑器或会话再重试。

## 5. 目标 Agent 实测清单

以下各项需要在装有对应客户端的机器上逐项执行并记录结果。当前均为**待实测**，不要据此承诺兼容。

| 目标 | 接入方式 | 检查项 | 结果 |
| --- | --- | --- | --- |
| Claude Code | Streamable HTTP + Bearer；stdio 桥接 | 工具发现（2026-10-23 实测 27 个）、上下文读取、页面读写全流程 | 通过（2026-10-21，Linux 客户端；2026-10-23 全量 27 工具回归） |
| Codex | Streamable HTTP + Bearer | 工具发现、`get_context`、`create_page`、页面写入可见 | 待实测 |
| OpenClaw | 优先 HTTP，必要时 stdio 桥接 | 自定义 header、协议版本协商、工具调用 | 待实测 |
| WorkBuddy | 优先 HTTP，必要时 stdio 桥接 | 本机地址访问、Token 配置方式 | 待实测 |
| 豆包办公 | 以客户端实际支持为准 | 是否支持本机 HTTP/stdio、鉴权字段 | 待实测 |
| 千问办公 | 以客户端实际支持为准 | 是否支持本机 HTTP/stdio、鉴权字段 | 待实测 |

每项至少记录：

1. 客户端版本与操作系统。
2. 使用的接入方式（HTTP 或 stdio）和配置片段。
3. `tools/list` 是否成功、工具数量。
4. 一次只读调用（`get_context` 或 `list_pages`）结果。
5. 一次写入调用（`create_page` 或 `append_content`）及客户端界面是否同步显示。
6. 失败时的错误码与客户端日志（隐去 Token）。

## 6. 已知限制

- 云端运行的 Agent 无法直接访问用户电脑的 `127.0.0.1`，需要另行解决连接方式。
- 需要完整 OAuth 授权流程的 Agent 不能直接使用当前的手工 Bearer Token 模式。
- 同一时刻只支持客户端当前工作区；跨工作区操作需先 `open_workspace`。
- 写入与界面编辑的并发只做了写后重读确认，尚未做并发实测。
- 数据库相关工具（`query_database` 及 5 个写工具）已于 2026-10-23 在运行中的客户端验证；单元格逐格读取仍是 N+1 次 FFI 调用。
- MCP 服务仅在桌面端启动（Linux/macOS/Windows），移动端没有入口。
- `search_notes` 的本地搜索来自 tantivy，只返回页面 ID 和标题，没有命中摘要；中文查询可能返回较宽的结果集。0.6.9 起文档写入/关闭时会立即刷新索引，索引提交后也会 reload reader，运行期新增内容可以立即搜到，不再依赖 30 秒轮询或重启。

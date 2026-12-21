# 用户确认的 66 项 MCP 工具

输入：`MCP工具建议清单.xlsx`（仓库外产品清单），2026-11-18。
按非空工具名称读取，共 66 项；表尾 8 项名称被清空，排除 MCP 管理、外部 MCP 配置、后台与发布部署工具。

2026-11-24 移除百度网盘授权和文件工具。当前保留清单中的 64 项，当时完整 MCP 注册表共 95 项。

2026-11-30 新增 `create_agent_automation`，注册表共 96 项。先在小马笔记的 MCP 工具设置中启用，然后传入当前 `workspace_id`、`name`、`instruction` 和 `trigger`。例如 `{"type":"cron","expr":"0 17 * * 5","timezone":"Asia/Shanghai"}` 表示每周五 17:00。单次任务用 `type: "once"` 和带时区偏移的未来 `at` 时间。客户端会校验时间并请求确认；确认后使用助手当前默认模型创建。原 `agent_automations` 的配置式调用仍可用。

实现约定：保留既有工具参数；新增动作使用明确枚举和类型化输入，复用业务服务。危险操作经客户端真人确认，不能用 Agent 自填 confirmation_id 代替。各平台不支持的动作必须明确报告能力状态。

「问 AI → 智能推理 → 对话设置 → 笔记工具设置」中的「文档编辑」同时控制 `document_text` 和 `document_blocks`。新用户默认启用；已保存的工具选择保持不变。外部 MCP 的权限仍单独设置。审批模式不改变工具开关。读取文本不要求写入审批；自动审批仍会确认删除操作。

长笔记用 `list_blocks` 按 `next_offset` 翻页，长文本块用 `document_text` 的 `get_block` 按 `next_offset` 读取，直到返回 `null`。局部编辑提供完整的 `expected_text`，按原文 UTF-16 偏移填写 `range.start` 和 `range.length`。

同页多处修改用 `document_blocks` 的 `batch_edit`，传 `workspace_id`、`page_id` 和 1 至 50 个 `edits`。每项提供 `block_id`、`expected_text` 和 `action`：`convert_block` 指定 `target_type`，`edit_text` 指定 `range` 与 `replacement_delta`，`format_text` 指定 `range` 与 `attributes`。同块的修改范围不能重叠。文本和格式修改还须启用 `document_text`。审批时整批预览一次；内容变化后请重新读取，写入结果不明时先回读，不要重复提交。

状态：实现中。实施范围、逐项进展和验证结果随代码更新；不以注册空处理器视为完成。

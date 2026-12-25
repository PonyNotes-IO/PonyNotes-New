use flowy_error::{ErrorCode, FlowyError};
use futures_util::{Stream, StreamExt, TryStreamExt};
use pin_project::pin_project;
use serde_json::Value;
use std::pin::Pin;
use std::task::{Context, Poll};
use tracing::{error, info, trace};

const STREAM_ANSWER_KEY: &str = "1";
const STREAM_METADATA_KEY: &str = "0";
const STREAM_THINKING_KEY: &str = "5";

// Only a server-confirmed pilot response can arm this guard. Dropping an
// unfinished local stream cancels that request, never a different conversation.
struct PilotStop(Option<reqwest::RequestBuilder>);

impl Drop for PilotStop {
  fn drop(&mut self) {
    if let (Some(request), Ok(runtime)) = (self.0.take(), tokio::runtime::Handle::try_current()) {
      runtime.spawn(async move {
        let _ = request.timeout(std::time::Duration::from_secs(5)).send().await;
      });
    }
  }
}

#[pin_project]
pub struct AISessionStream {
  #[pin]
  stream: Pin<Box<dyn Stream<Item = Result<Value, FlowyError>> + Send>>,
}

impl AISessionStream {
  pub fn new<S>(stream: S) -> Self
  where
    S: Stream<Item = Result<Value, FlowyError>> + Send + 'static,
  {
    AISessionStream {
      stream: Box::pin(stream),
    }
  }
}

#[derive(Debug, Clone)]
pub enum AISessionStreamValue {
  Answer { value: String },
  Metadata { value: Value },
  Thinking { value: String },
}

impl Stream for AISessionStream {
  type Item = Result<AISessionStreamValue, FlowyError>;

  fn poll_next(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<Option<Self::Item>> {
    let mut this = self.as_mut().project();

    match futures_util::ready!(this.stream.as_mut().poll_next(cx)) {
      Some(Ok(value)) => match value {
        Value::Object(mut value) => {
          // 检查是否有元数据 (key = "0")
          if let Some(metadata) = value.remove(STREAM_METADATA_KEY) {
            trace!("[AISession] 收到元数据: {:?}", metadata);
            return Poll::Ready(Some(Ok(AISessionStreamValue::Metadata { value: metadata })));
          }

          // 检查是否有答案内容 (key = "1")
          if let Some(answer) = value
            .remove(STREAM_ANSWER_KEY)
            .and_then(|s| s.as_str().map(ToString::to_string))
          {
            trace!("[AISession] 收到答案片段: {}", answer);
            return Poll::Ready(Some(Ok(AISessionStreamValue::Answer { value: answer })));
          }

          // 检查是否有思考内容 (key = "5")
          if let Some(thinking) = value
            .remove(STREAM_THINKING_KEY)
            .and_then(|s| s.as_str().map(ToString::to_string))
          {
            trace!("[AISession] 收到思考片段: {}", thinking);
            return Poll::Ready(Some(Ok(AISessionStreamValue::Thinking { value: thinking })));
          }

          // 无效的流值
          error!("[AISession] 收到无效的流值: {:?}", value);
          Poll::Ready(Some(Err(FlowyError::new(
            ErrorCode::InvalidParams,
            format!("无效的流值: {:?}", value),
          ))))
        },
        _ => {
          error!("[AISession] 收到意外的JSON类型: {:?}", value);
          Poll::Ready(Some(Err(FlowyError::new(
            ErrorCode::InvalidParams,
            format!("意外的JSON类型: {:?}", value),
          ))))
        },
      },
      Some(Err(err)) => {
        error!("[AISession] 流错误: {:?}", err);
        Poll::Ready(Some(Err(err)))
      },
      None => {
        trace!("[AISession] 流结束");
        Poll::Ready(None)
      },
    }
  }
}

/// 调用新的 AI 会话接口（支持图片和文件）
pub async fn stream_ai_session(
  base_url: &str,
  message: &str,
  preferred_model: Option<String>,
  token: Option<String>,
  enable_thinking: bool,
  enable_web_search: bool,
  workspace_id: Option<String>,
  knowledge_search: bool,
) -> Result<AISessionStream, FlowyError> {
  stream_ai_session_with_attachments(
    base_url,
    message,
    preferred_model,
    token,
    enable_thinking,
    enable_web_search,
    None,
    None,
    workspace_id,
    knowledge_search,
  )
  .await
}

/// 调用新的 AI 会话接口（完整版本，支持图片和文件）
/// workspace_id: 当前工作空间ID，用于协作区场景，使AI消耗workspace owner的配额
pub async fn stream_ai_session_with_attachments(
  base_url: &str,
  message: &str,
  preferred_model: Option<String>,
  token: Option<String>,
  enable_thinking: bool,
  enable_web_search: bool,
  images: Option<Vec<String>>,           // base64编码的图片
  files: Option<Vec<serde_json::Value>>, // 文件数据
  workspace_id: Option<String>,          // 当前工作空间ID（协作区资源归属）
  knowledge_search: bool,
) -> Result<AISessionStream, FlowyError> {
  use reqwest::Client;
  use std::time::Duration;

  let url = format!("{}/api/ai/chat/session", base_url);
  info!("[AISession] 准备调用AI会话接口: {}", url);
  info!(
    "[AISession] 参数 - model: {:?}, enable_thinking: {}, enable_web_search: {}, has_images: {}, has_files: {}",
    preferred_model,
    enable_thinking,
    enable_web_search,
    images.is_some(),
    files.is_some()
  );

  let client = Client::builder()
    .danger_accept_invalid_certs(true)  // 接受自签名证书
    .user_agent("AppFlowyClient/0.9.9")  // 添加User-Agent
    .connect_timeout(Duration::from_secs(30))  // 仅限制连接建立时间
    // 不设置 timeout()，避免对 SSE 流式传输施加总时限
    // DeepSeek 深度思考模式回答复杂问题可能需要数分钟
    .build()
    .map_err(|e| {
      error!("[AISession] 创建HTTP客户端失败: {}", e);
      FlowyError::new(ErrorCode::Internal, format!("创建HTTP客户端失败: {}", e))
    })?;
  let mut body = serde_json::json!({
    "message": message,
  });

  if let Some(model) = preferred_model {
    body["preferred_model"] = serde_json::Value::String(model);
  }

  if enable_thinking {
    body["enable_thinking"] = serde_json::Value::Bool(true);
  }

  if enable_web_search {
    body["enable_web_search"] = serde_json::Value::Bool(true);
  }

  // 添加图片数据
  if let Some(imgs) = images {
    if !imgs.is_empty() {
      body["has_images"] = serde_json::Value::Bool(true);
      body["images"] =
        serde_json::Value::Array(imgs.into_iter().map(serde_json::Value::String).collect());
    }
  }

  // 添加文件数据
  if let Some(fs) = files {
    if !fs.is_empty() {
      body["has_files"] = serde_json::Value::Bool(true);
      body["files"] = serde_json::Value::Array(fs);
    }
  }

  // 添加workspace_id（协作区场景：消耗workspace owner的AI配额）
  if let Some(ws_id) = workspace_id {
    body["workspace_id"] = serde_json::Value::String(ws_id);
    info!("[AISession] 已添加 workspace_id 到请求体");
  }

  let request_id = uuid::Uuid::new_v4().to_string();
  let mut request = client.post(&url).json(&body);
  if !knowledge_search
    && cfg!(any(target_os = "windows", target_os = "macos", target_os = "linux"))
  {
    request = request.header("X-Pony-AI-Request", &request_id);
  }
  let stop = token.as_ref().map(|access| {
    client.post(format!("{base_url}/api/ai/credits/requests/{request_id}/stop")).bearer_auth(access)
  });

  // 添加 Authorization header（如果提供了 token）
  if let Some(token) = token {
    let token_preview = if token.len() > 20 {
      format!("{}...", &token[..20])
    } else {
      token.clone()
    };
    request = request.header("Authorization", format!("Bearer {}", token));
    info!(
      "[AISession] 已添加 Authorization header，token长度: {}",
      token.len()
    );
    trace!("[AISession] Token 预览: {}", token_preview);
  } else {
    error!("[AISession] 未提供 token，请求将失败");
  }

  info!("[AISession] 开始发送POST请求到: {}", url);
  let resp = request.send().await.map_err(|e| {
    error!("[AISession] 请求失败: {}", e);
    error!("[AISession] 错误详情: {:?}", e);

    // 根据错误类型返回更友好的错误消息
    let error_message = if e.is_connect() {
      error!("[AISession] 连接错误 - 网络问题或服务器不可达");
      "AI 服务连接失败，请检查网络连接后重试。".to_string()
    } else if e.is_timeout() {
      error!("[AISession] 请求超时");
      "AI 服务响应超时，请稍后重试。".to_string()
    } else {
      // 其他错误，使用 sanitize_ai_error_message 清洗
      format!("HTTP请求失败: {}", e)
    };

    FlowyError::new(ErrorCode::Internal, error_message)
  })?;

  let status = resp.status();
  let response_url = resp.url().clone();
  info!("[AISession] 收到响应");
  info!("[AISession]   - 状态码: {}", status);
  info!("[AISession]   - 实际请求URL: {}", response_url);
  info!("[AISession]   - 响应头: {:?}", resp.headers());

  if !resp.status().is_success() {
    let status = resp.status();
    let error_text = resp
      .text()
      .await
      .unwrap_or_else(|_| "无法读取错误信息".to_string());
    error!("[AISession] 服务器返回错误: {} - {}", status, error_text);
    error!("[AISession] 请求URL: {}", url);
    error!("[AISession] 实际响应URL: {}", response_url);

    // 解析后端返回的 JSON 错误结构（如果可能）
    let parsed_json = serde_json::from_str::<serde_json::Value>(&error_text).ok();
    let code_str = parsed_json
      .as_ref()
      .and_then(|v| v.get("code"))
      .and_then(|v| v.as_str());
    let message_str = parsed_json
      .as_ref()
      .and_then(|v| v.get("message"))
      .and_then(|v| v.as_str());

    if matches!(code_str, Some("AI_CREDITS_INSUFFICIENT" | "AI_INPUT_LIMIT" | "AI_PRICE_PAUSED"
      | "AI_REQUEST_RELEASED" | "AI_REQUEST_EXISTS" | "AI_REQUEST_CONFLICT")) {
      return Err(FlowyError::new(ErrorCode::Internal, message_str.unwrap_or("请查看 AI 积分明细").to_owned()));
    }
    // 处理 402 Payment Required 错误（AI 使用次数用尽）
    if status == 402 && code_str == Some("AI_LIMIT_EXCEEDED") {
      let message = message_str
        .unwrap_or("AI调用次数已用完，请升级订阅或购买补充包")
        .to_string();
      info!("[AISession] AI使用次数用尽: {}", message);
      return Err(FlowyError::new(ErrorCode::AIResponseLimitExceeded, message));
    }

    // 处理 404 Not Found 错误（未找到订阅计划）
    if status == 404 && code_str == Some("SUBSCRIPTION_NOT_FOUND") {
      // 这里直接把后端返回的 message 透传给前端，在对话中显示给用户
      let message = message_str
        .unwrap_or("抱歉，您还未开启订阅计划，AI暂时不可用。")
        .to_string();
      info!("[AISession] 订阅计划不存在: {}", message);
      // 使用非 Internal 的错误码，确保前端能够显示这条消息
      return Err(FlowyError::new(ErrorCode::LimitedByWorkspacePlan, message));
    }

    // 处理 502/503/504 网关错误（服务器暂时不可用）
    if status == 502 || status == 503 || status == 504 {
      let message = if let Some(msg) = message_str {
        // 如果后端返回了友好的错误消息，使用它
        msg.to_string()
      } else {
        // 否则使用默认的友好提示
        format!("AI 服务暂时不可用（网关错误 {}），请稍后重试。", status)
      };
      error!("[AISession] 网关错误 {}: {}", status, message);
      // 使用 Internal 错误码，但消息会被 sanitize_ai_error_message 清洗
      return Err(FlowyError::new(ErrorCode::Internal, message));
    }

    // 处理 500 内部服务器错误
    if status == 500 {
      let message = message_str
        .unwrap_or("AI 服务内部错误，请稍后重试。")
        .to_string();
      error!("[AISession] 服务器内部错误: {}", message);
      return Err(FlowyError::new(ErrorCode::Internal, message));
    }

    // 其他错误，使用 sanitize_ai_error_message 清洗错误消息
    let error_message = format!("服务器返回错误: {} - {}", status, error_text);
    return Err(FlowyError::new(ErrorCode::Internal, error_message));
  }

  // 解析 SSE 流 - 使用缓冲区处理跨chunk的JSON行
  use futures_util::stream::StreamExt as _;

  struct StreamState {
    request_id: String,
    pilot: PilotStop,
    resp: reqwest::Response,
    incomplete_utf8: Vec<u8>,
    buffer: String,
    pending_jsons: Vec<Value>,
    enable_thinking: bool,
    response_model_logged: bool,
    /// SSE 流内错误事件（HTTP 200 + 错误体）。检测到后先把本轮已解析的正常分片
    /// 发完，再把它作为 Err 抛出，交由 chat.rs 的错误分支统一处理。
    pending_error: Option<String>,
  }

  let confirmed = resp.headers().get("X-Pony-AI-Request")
    .and_then(|v| v.to_str().ok()) == Some(request_id.as_str());
  let initial_state = StreamState {
    request_id,
    pilot: PilotStop(stop.filter(|_| confirmed)),
    resp,
    incomplete_utf8: Vec::new(),
    buffer: String::new(),
    pending_jsons: Vec::new(),
    enable_thinking,
    response_model_logged: false,
    pending_error: None,
  };

  let stream = futures_util::stream::unfold(initial_state, |mut state| async move {
    // 如果有待处理的JSON，先返回它们
    if let Some(json) = state.pending_jsons.pop() {
      return Some((Ok(json), state));
    }

    // 【修复按钮卡死 2026-07-30】待发分片已清空，此时抛出 SSE 流内错误。
    // 用 Internal 码是有意的：chat.rs 对 Internal/RequestTimeout 走 `break`，
    // 会同时发出 StreamChatMessageError **与** FinishStreaming 两个通知，
    // Dart 侧任一到达都能把 promptResponseState 复位、发送按钮恢复可用。
    if let Some(msg) = state.pending_error.take() {
      return Some((Err(FlowyError::new(ErrorCode::Internal, msg)), state));
    }

    loop {
      match state.resp.chunk().await {
        Ok(Some(bytes)) => {
          // A network chunk may end inside a Chinese character, even in a receipt.
          state.incomplete_utf8.extend_from_slice(&bytes);
          let end = match std::str::from_utf8(&state.incomplete_utf8) {
            Err(e) if e.error_len().is_none() => e.valid_up_to(),
            _ => state.incomplete_utf8.len(),
          };
          let text = String::from_utf8_lossy(&state.incomplete_utf8[..end]);
          trace!("[AISession] 收到原始数据: {}", text);

          // 将新数据追加到缓冲区
          state.buffer.push_str(&text);
          state.incomplete_utf8.drain(..end);

          // 尝试从缓冲区提取完整的JSON行
          let mut results = Vec::new();
          let mut lines: Vec<&str> = state.buffer.lines().collect();
          let mut last_incomplete_line = String::new();

          // 检查最后一行是否完整（有换行符结尾）
          if !state.buffer.ends_with('\n') && !lines.is_empty() {
            // 最后一行可能不完整，保留到下次
            if let Some(last_line) = lines.pop() {
              last_incomplete_line = last_line.to_string();
            }
          }

          // 解析所有完整的行
          for line in lines {
            let line = line.trim();
            if line.is_empty() {
              continue;
            }

            trace!("[AISession] 处理行: [{}] (长度: {})", line, line.len());

            // 处理SSE格式：检查是否是 "data: " 开头
            // 使用 strip_prefix 更安全，避免索引越界
            let json_str = if let Some(rest) = line.strip_prefix("data: ") {
              rest.trim() // 去掉 "data: " 前缀并去除前后空格
            } else {
              line.trim()
            };

            trace!(
              "[AISession] 提取的JSON字符串: [{}] (长度: {})",
              json_str,
              json_str.len()
            );

            // 处理 [DONE] 标记（流结束标记）
            if json_str == "[DONE]" {
              trace!("[AISession] 收到流结束标记 [DONE]");
              continue; // 跳过，流会在后续自然结束
            }

            // 如果去掉前缀后为空，跳过
            if json_str.is_empty() {
              trace!("[AISession] 跳过空行");
              continue;
            }

            // 解析 JSON
            match serde_json::from_str::<Value>(json_str) {
              Ok(mut json) => {
                if state.pilot.0.is_some() && json["billing"]["request_id"] == state.request_id {
                  state.pilot.0 = None;
                  results.push(serde_json::json!({"0":{"pilot_billing":json["billing"]}}));
                  if json["error"].is_null() {
                    continue;
                  }
                }
                trace!("[AISession] 成功解析JSON: {:?}", json);

                // 【优先处理】检测 SSE 流中的错误事件（如 Bot 无权限、模型不存在等）
                // 部分 API 以 HTTP 200 + SSE 错误体返回，而非 HTTP 4xx/5xx
                // 格式: {"error":{"code":"...","message":"..."}}
                if let Value::Object(ref obj) = json {
                  if let Some(error_obj) = obj.get("error").and_then(|e| e.as_object()) {
                    let code = error_obj
                      .get("code")
                      .and_then(|c| c.as_str())
                      .unwrap_or("Unknown");
                    let message = error_obj
                      .get("message")
                      .and_then(|m| m.as_str())
                      .unwrap_or("AI服务返回未知错误");
                    error!(
                      "[AISession] SSE流中收到错误事件: code={}, message={}",
                      code, message
                    );

                    // 【修复按钮卡死 2026-07-30】此处原先把错误包装成 STREAM_ANSWER_KEY，
                    // 即**当作正常回答**推给界面。后果是：错误文字能显示，但
                    // StreamChatMessageError 通知从不发出，Dart 侧
                    // chatErrorMessageCallback → didFinishAnswerStream 这条复位链路
                    // 因而不触发，promptResponseState 永远停在 streamingAnswer，
                    // 发送按钮卡在「停止」形态，用户再也发不出下一条。
                    //
                    // 改为记为待抛错误：本轮已解析的正常分片先发完，随后作为 Err 抛出，
                    // 交由 chat.rs 的错误分支统一处理（它会调用 sanitize_ai_error_message，
                    // 把 429/超时等原始英文报文换成中文提示，顺带解决"甩英文原文"的问题）。
                    state.pending_error = Some(format!("{code}: {message}"));
                    break;
                  }
                }

                // 从OpenAI兼容格式转换为内部格式
                // OpenAI格式: {"choices":[{"delta":{"content":"text"}}]}
                // 豆包格式: {"choices":[{"delta":{"content":"","reasoning_content":"text"}}]}
                // 内部格式: {"1": "text"} 或 {"0": metadata, "1": "text"}
                if let Value::Object(ref mut obj) = json {
                  // 上游通常在每个 SSE 分片中重复返回 model，每次请求只记录一次。
                  if !state.response_model_logged {
                    if let Some(model) = obj
                      .get("model")
                      .and_then(Value::as_str)
                      .filter(|model| !model.trim().is_empty())
                    {
                      info!("[AISession] 上游响应 model={}", model);
                      state.response_model_logged = true;
                    }
                  }

                  if let Some(choices) = obj.get("choices").and_then(|c| c.as_array()) {
                    if let Some(first_choice) = choices.first() {
                      // 检查是否是流结束标记（finish_reason为stop）
                      if let Some(finish_reason) =
                        first_choice.get("finish_reason").and_then(|f| f.as_str())
                      {
                        if finish_reason == "stop" && first_choice["delta"]["content"].as_str().unwrap_or_default().is_empty() {
                          trace!("[AISession] 收到流结束标记 (finish_reason=stop)，跳过");
                          continue; // 跳过这个chunk，不添加到results
                        }
                      }

                      if let Some(delta) = first_choice.get("delta").and_then(|d| d.as_object()) {
                        // 独立提取 content 和 reasoning_content，分别处理
                        let content = delta
                          .get("content")
                          .and_then(|c| c.as_str())
                          .filter(|s| !s.is_empty());

                        let reasoning_content = delta
                          .get("reasoning_content")
                          .and_then(|c| c.as_str())
                          .filter(|s| !s.is_empty());

                        if content.is_none() && reasoning_content.is_none() {
                          trace!("[AISession] delta中没有找到content或reasoning_content，跳过");
                          // 即使没有内容，也要检查是否有联网搜索来源
                        } else {
                          // 如果有思考内容，仅在用户开启深度思考时才转发
                          // doubao-seed 等思考模型默认返回 reasoning_content，
                          // 只有 enable_thinking=true 时才显示给用户
                          if let Some(thinking_text) = reasoning_content {
                            if state.enable_thinking {
                              let mut thinking_obj = serde_json::Map::new();
                              thinking_obj.insert(
                                STREAM_THINKING_KEY.to_string(),
                                Value::String(thinking_text.to_string()),
                              );
                              trace!("[AISession] 转换思考内容: {:?}", thinking_text);
                              results.push(Value::Object(thinking_obj));
                            } else {
                              trace!(
                                "[AISession] 收到 reasoning_content 但 enable_thinking=false，跳过"
                              );
                            }
                          }

                          // 如果有正常回答内容，作为 STREAM_ANSWER_KEY (key="1") 输出
                          if let Some(content_text) = content {
                            let mut internal_obj = serde_json::Map::new();
                            internal_obj.insert(
                              STREAM_ANSWER_KEY.to_string(),
                              Value::String(content_text.to_string()),
                            );
                            trace!("[AISession] 转换为内部格式: {:?}", content_text);
                            results.push(Value::Object(internal_obj));
                          }
                        }

                        // 【关键修复】Ark API 会在 choices 所在的同一 JSON 对象里返回 references，
                        // 必须在 continue 之前提取，否则 continue 会跳过后面的 references 检查。
                        // 同时处理 DashScope (通义千问) 的 search_info.search_results 格式。
                        let references_opt = obj.get("references").and_then(|r| r.as_array());
                        let search_results_opt = obj
                          .get("search_info")
                          .and_then(|si| si.get("search_results"))
                          .and_then(|sr| sr.as_array());

                        let refs_to_process = references_opt.or(search_results_opt);
                        if let Some(refs) = refs_to_process {
                          if !refs.is_empty() {
                            let converted: Vec<Value> = refs
                              .iter()
                              .filter_map(|r| {
                                let url = r.get("url").and_then(|u| u.as_str())?;
                                let title =
                                  r.get("title").and_then(|t| t.as_str()).unwrap_or_else(|| {
                                    r.get("site_name")
                                      .and_then(|s| s.as_str())
                                      .unwrap_or("未知来源")
                                  });
                                Some(serde_json::json!({
                                  "id": url,
                                  "name": title,
                                  "source": url,
                                }))
                              })
                              .collect();
                            if !converted.is_empty() {
                              let mut meta_obj = serde_json::Map::new();
                              meta_obj
                                .insert(STREAM_METADATA_KEY.to_string(), Value::Array(converted));
                              trace!(
                                "[AISession] 从choices同层提取联网搜索来源: {} 条",
                                meta_obj.len()
                              );
                              results.push(Value::Object(meta_obj));
                            }
                          }
                        }

                        // 已经直接push到results，跳过后续的 results.push(json)
                        continue;
                      }
                    }
                  }

                  // 处理独立的联网搜索来源事件 - 某些 Ark 模型将 references 作为单独 JSON 对象推送
                  // 格式: {"references": [{"url": "...", "title": "...", "content": "..."}]}
                  // 注意：如果已经在 choices 块里提取过了，这里可能不会再出现；
                  // 但为了兼容性仍然保留此处理逻辑，并在处理后 continue 避免双重推送。
                  if let Some(references) = obj.get("references").and_then(|r| r.as_array()) {
                    if !references.is_empty() {
                      let converted: Vec<Value> = references
                        .iter()
                        .filter_map(|r| {
                          let url = r.get("url").and_then(|u| u.as_str())?;
                          let title = r
                            .get("title")
                            .and_then(|t| t.as_str())
                            .unwrap_or("未知来源");
                          Some(serde_json::json!({
                            "id": url,
                            "name": title,
                            "source": url,
                          }))
                        })
                        .collect();
                      if !converted.is_empty() {
                        let mut meta_obj = serde_json::Map::new();
                        meta_obj.insert(STREAM_METADATA_KEY.to_string(), Value::Array(converted));
                        trace!("[AISession] 转换独立联网搜索来源: {} 条", meta_obj.len());
                        results.push(Value::Object(meta_obj));
                      }
                    }
                    // 【修复】已处理完毕，跳过后面的 results.push(json)，避免推送无法识别的原始 JSON
                    continue;
                  }

                  // 处理 DashScope (通义千问) 独立搜索结果事件
                  // 格式: {"search_info": {"search_results": [{"url": "...", "title": "...", ...}]}}
                  if let Some(search_results) = obj
                    .get("search_info")
                    .and_then(|si| si.get("search_results"))
                    .and_then(|sr| sr.as_array())
                  {
                    if !search_results.is_empty() {
                      let converted: Vec<Value> = search_results
                        .iter()
                        .filter_map(|r| {
                          let url = r.get("url").and_then(|u| u.as_str())?;
                          let title =
                            r.get("title").and_then(|t| t.as_str()).unwrap_or_else(|| {
                              r.get("site_name")
                                .and_then(|s| s.as_str())
                                .unwrap_or("未知来源")
                            });
                          Some(serde_json::json!({
                            "id": url,
                            "name": title,
                            "source": url,
                          }))
                        })
                        .collect();
                      if !converted.is_empty() {
                        let mut meta_obj = serde_json::Map::new();
                        meta_obj.insert(STREAM_METADATA_KEY.to_string(), Value::Array(converted));
                        trace!("[AISession] 转换 DashScope 搜索来源: {} 条", meta_obj.len());
                        results.push(Value::Object(meta_obj));
                      }
                    }
                    continue;
                  }
                }

                // 其他未知 JSON 格式，静默忽略（不推送到 results，避免触发"无效的流值"错误）
                trace!("[AISession] 收到未知格式 JSON，忽略: {:?}", json);
              },
              Err(e) => {
                error!(
                  "[AISession] JSON解析失败: {} - 原始行: [{}] - 提取的JSON字符串: [{}]",
                  e, line, json_str
                );
                // 尝试调试：打印前几个字符的ASCII码
                let first_chars: String = json_str
                  .chars()
                  .take(20)
                  .map(|c| {
                    if c.is_control() {
                      format!("\\x{:02x}", c as u8)
                    } else {
                      c.to_string()
                    }
                  })
                  .collect();
                error!("[AISession] JSON字符串前20个字符: {}", first_chars);
              },
            }
          }

          // 更新缓冲区为未完成的行
          state.buffer = last_incomplete_line;

          // 如果有成功解析的JSON，保存到pending并返回第一个
          if !results.is_empty() {
            // 反转顺序，因为pop是从后面取
            results.reverse();
            let first = results.pop().unwrap();
            state.pending_jsons = results;
            return Some((Ok(first), state));
          }

          // 本轮没有正常分片时，若已记录 SSE 错误需就地抛出：
          // 闭包顶部那次检查要等本次返回后才会执行，而下面的 `continue` 会直接
          // 回到读取下一个 chunk，错误将被拖延甚至（流随后结束时）永久丢失。
          if let Some(msg) = state.pending_error.take() {
            return Some((Err(FlowyError::new(ErrorCode::Internal, msg)), state));
          }

          // 没有成功解析的JSON，继续读取下一个chunk
          continue;
        },
        Ok(None) => {
          state.pilot.0 = None;
          // 流结束前若仍有未抛出的 SSE 错误，必须在此抛出，
          // 否则下面会直接 return None，错误被吞掉、界面又会卡在「停止」态。
          if let Some(msg) = state.pending_error.take() {
            return Some((Err(FlowyError::new(ErrorCode::Internal, msg)), state));
          }

          // 流结束，检查缓冲区是否还有数据
          if !state.buffer.is_empty() {
            let line = state.buffer.trim();
            if !line.is_empty() {
              trace!("[AISession] 流结束，尝试解析剩余数据: {}", line);

              // 处理SSE格式
              let json_str = if line.starts_with("data: ") {
                &line[6..]
              } else {
                line
              };

              // 跳过 [DONE] 标记
              if json_str.trim() != "[DONE]" {
                match serde_json::from_str::<Value>(json_str) {
                  Ok(mut json) => {
                    // 转换为内部格式（与上面相同的逻辑）
                    if let Value::Object(ref mut obj) = json {
                      if let Some(choices) = obj.get("choices").and_then(|c| c.as_array()) {
                        if let Some(first_choice) = choices.first() {
                          // 检查是否是流结束标记（finish_reason为stop）
                          if let Some(finish_reason) =
                            first_choice.get("finish_reason").and_then(|f| f.as_str())
                          {
                            if finish_reason == "stop" {
                              trace!("[AISession] 流结束时收到finish_reason=stop标记，正常结束");
                              state.buffer.clear();
                              return None; // 正常结束流
                            }
                          }

                          if let Some(delta) = first_choice.get("delta").and_then(|d| d.as_object())
                          {
                            if let Some(content) = delta
                              .get("content")
                              .and_then(|c| c.as_str())
                              .filter(|s| !s.is_empty())
                            {
                              let mut internal_obj = serde_json::Map::new();
                              internal_obj.insert(
                                STREAM_ANSWER_KEY.to_string(),
                                Value::String(content.to_string()),
                              );
                              if let Some(metadata) = obj.get("metadata") {
                                internal_obj
                                  .insert(STREAM_METADATA_KEY.to_string(), metadata.clone());
                              }
                              json = Value::Object(internal_obj);
                              state.buffer.clear();
                              return Some((Ok(json), state));
                            }
                          }
                        }
                      }
                    }
                    // 如果没有有效内容，直接结束流
                    trace!("[AISession] 流结束时没有找到有效内容，正常结束");
                    state.buffer.clear();
                    return None;
                  },
                  Err(e) => {
                    error!(
                      "[AISession] 流结束时JSON解析失败: {} - 原始数据: {}",
                      e, json_str
                    );
                  },
                }
              }
            }
          }
          trace!("[AISession] 流结束");
          return None;
        },
        Err(e) => {
          state.pilot.0 = None;
          error!("[AISession] 读取流失败: {}", e);
          let err = FlowyError::new(ErrorCode::Internal, format!("读取流失败: {}", e));
          return Some((Err(err), state));
        },
      }
    }
  });

  Ok(AISessionStream::new(stream))
}

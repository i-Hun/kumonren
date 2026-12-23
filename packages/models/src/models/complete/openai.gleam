//// Adapter of the provider port: one request to an OpenAI-compatible endpoint
//// (ADR-0042). It never retries: the bridge sends once, follows no redirect
//// and verifies TLS.

import ffi
import gleam/bit_array
import gleam/bool
import gleam/dynamic/decode.{type Decoder}
import gleam/erlang/process
import gleam/http
import gleam/http/request.{type Request}
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleam/uri
import models/domain
import models/input
import models/ports

/// A longer reply is not read as JSON: Erlang cannot decode huge numbers.
const reply_byte_limit = 1_000_000

/// The longest sleep the BEAM accepts is `2^32 - 1` ms, so a larger number of
/// seconds cannot be waited for and its `Retry-After` is unreadable.
const max_retry_after_seconds = 4_294_967

/// Time on top of the timeout of the client before the call is given up.
pub const grace_ms = 1000

pub opaque type Endpoint {
  Endpoint(request: Request(String), timeout_ms: Int)
}

/// Names the value that cannot be used: `url`, `key` or `timeout_ms`.
pub fn endpoint(
  url url: String,
  key key: String,
  timeout_ms timeout_ms: Int,
) -> Result(Endpoint, String) {
  use base <- result.try(request.to(url) |> result.replace_error("url"))
  use <- bool.guard(
    // The client gets a URL, where an IPv6 address would need brackets.
    when: base.host == ""
      || string.contains(base.host, ":")
      || base.query != None
      || option.unwrap(base.port, 1) > 65_535,
    return: Error("url"),
  )
  use <- bool.guard(when: !is_key(key), return: Error("key"))
  use <- bool.guard(when: timeout_ms < 1, return: Error("timeout_ms"))
  let path = trim_slashes(base.path) <> "/chat/completions"
  let request =
    base
    |> request.set_method(http.Post)
    |> request.set_path(path)
    |> request.set_header("authorization", "Bearer " <> key)
    |> request.set_header("content-type", "application/json")
    // A reused connection lets the client send a request a second time.
    |> request.set_header("connection", "close")
  Ok(Endpoint(request:, timeout_ms:))
}

/// Printable ASCII without spaces: anything else could add a header.
fn is_key(key: String) -> Bool {
  key != ""
  && list.all(string.to_utf_codepoints(key), fn(codepoint) {
    let code = string.utf_codepoint_to_int(codepoint)
    code > 32 && code < 127
  })
}

fn trim_slashes(path: String) -> String {
  case string.ends_with(path, "/") {
    True -> trim_slashes(string.drop_end(path, 1))
    False -> path
  }
}

pub fn provider(endpoint: Endpoint) -> ports.Provider {
  ports.Provider(send: fn(request) { send(endpoint, request) })
}

fn send(
  endpoint: Endpoint,
  wanted: ports.Request,
) -> Result(domain.Answer, ports.Interrupted) {
  use asked <- result.try(
    input.parse(wanted.input)
    |> result.replace_error(ports.Interrupted(domain.Unusable("invalid_input"))),
  )
  let http_request =
    request.set_body(endpoint.request, body(wanted, asked) |> json.to_string)
  use response <- result.try(dispatch(http_request, endpoint.timeout_ms))
  read(response, asked.tools)
}

/// A process of its own: a late message of the client does not reach the
/// caller, and the call ends in time whatever the client does.
fn dispatch(
  http_request: Request(String),
  timeout_ms: Int,
) -> Result(#(Int, List(#(String, String)), BitArray), ports.Interrupted) {
  let inbox = process.new_subject()
  let caller =
    process.spawn_unlinked(fn() {
      let sent =
        ffi.http_post(
          url: request.to_uri(http_request) |> uri.to_string,
          // The content type is an argument of its own.
          headers: list.filter(http_request.headers, fn(header) {
            header.0 != "content-type"
          }),
          content_type: "application/json",
          body: bit_array.from_string(http_request.body),
          timeout_ms:,
        )
      process.send(inbox, Some(sent))
    })
  let monitor = process.monitor(caller)
  let selector =
    process.new_selector()
    |> process.select(inbox)
    |> process.select_specific_monitor(monitor, fn(_) { None })
  let received =
    process.selector_receive(from: selector, within: timeout_ms + grace_ms)
  process.demonitor_process(monitor)
  case received {
    Ok(Some(Ok(response))) -> Ok(response)
    Ok(Some(Error(error))) -> Error(ports.Interrupted(failure(error)))
    Ok(None) -> Error(ports.Interrupted(domain.Lost("connection")))
    Error(Nil) -> {
      process.kill(caller)
      Error(ports.Interrupted(domain.Lost("timeout")))
    }
  }
}

/// `tls` did not let the request leave and a repeat cannot fix a certificate;
/// no connection at all may be repeated.
fn failure(error: ffi.HttpFailure) -> domain.Failure {
  case error {
    ffi.HttpTimeout -> domain.Lost("timeout")
    ffi.HttpTls -> domain.Unusable("tls")
    ffi.HttpUnreachable -> domain.NotConnected
    ffi.HttpBroken -> domain.Lost("connection")
  }
}

/// A whole number of seconds of `Retry-After` that fits the timer of the BEAM.
/// Anything else the provider put there, a date or a huge value included, is
/// unreadable and stops the series.
fn retry_after(headers: List(#(String, String))) -> domain.Wait {
  case list.find(headers, fn(header) { header.0 == "retry-after" }) {
    Error(Nil) -> domain.NotAsked
    Ok(#(_, value)) ->
      case int.parse(string.trim(value)) {
        Ok(seconds) if seconds >= 0 && seconds <= max_retry_after_seconds ->
          domain.AskedMs(seconds * 1000)
        _ -> domain.Unreadable
      }
  }
}

fn body(wanted: ports.Request, asked: input.Input) -> Json {
  let fields = [
    #("model", json.string(wanted.route)),
    #("max_tokens", json.int(wanted.max_output_tokens)),
    #("messages", json.array(asked.messages, message_json)),
  ]
  // Providers refuse an empty list of tools.
  json.object(case asked.tools {
    [] -> fields
    tools -> list.append(fields, [#("tools", json.array(tools, tool_json))])
  })
}

fn message_json(message: input.Message) -> Json {
  case message {
    input.Text(role:, content:) ->
      json.object([
        #("role", json.string(role)),
        #("content", json.string(content)),
      ])
    input.Assistant(content:, reasoning:, calls:) -> {
      let calls = case calls {
        [] -> []
        _ -> [#("tool_calls", json.array(calls, call_json))]
      }
      // A model that did not think may not know the field.
      let rest = case reasoning {
        "" -> calls
        _ -> [#("reasoning_content", json.string(reasoning)), ..calls]
      }
      json.object([
        #("role", json.string("assistant")),
        #("content", json.string(content)),
        ..rest
      ])
    }
    input.ToolResult(call_id:, content:) ->
      json.object([
        #("role", json.string("tool")),
        #("tool_call_id", json.string(call_id)),
        #("content", json.string(content)),
      ])
  }
}

fn call_json(call: input.ToolCall) -> Json {
  let function = [
    #("name", json.string(input.wire_name(call.name))),
    #("arguments", json.string(call.arguments)),
  ]
  json.object([
    #("id", json.string(call.id)),
    #("type", json.string("function")),
    #("function", json.object(function)),
  ])
}

fn tool_json(tool: input.Tool) -> Json {
  let function = [
    #("name", json.string(input.wire_name(tool.name))),
    #("description", json.string(tool.description)),
    #("parameters", tool.parameters),
  ]
  json.object([
    #("type", json.string("function")),
    #("function", json.object(function)),
  ])
}

type Completion {
  Completion(
    model: String,
    content: String,
    reasoning: String,
    calls: List(input.ToolCall),
    /// The output limit ended the reply.
    cut: Bool,
    input_tokens: Int,
    output_tokens: Int,
  )
}

/// Neither the body nor a header of a refusal leaves this module: a header is
/// read only as `Retry-After`.
fn read(
  reply: #(Int, List(#(String, String)), BitArray),
  tools: List(input.Tool),
) -> Result(domain.Answer, ports.Interrupted) {
  let invalid = ports.Interrupted(domain.Lost("invalid_reply"))
  let #(status, headers, bytes) = reply
  use <- bool.lazy_guard(status != 200, fn() {
    Error(
      ports.Interrupted(domain.Refused(status:, wait: retry_after(headers))),
    )
  })
  use <- bool.guard(
    when: bit_array.byte_size(bytes) > reply_byte_limit,
    return: Error(ports.Interrupted(domain.Lost("reply_too_large"))),
  )
  use text <- result.try(
    bit_array.to_string(bytes) |> result.replace_error(invalid),
  )
  use completion <- result.try(
    json.parse(from: text, using: completion_decoder())
    |> result.replace_error(invalid),
  )
  let calls = json.array(completion.calls, output_call_json(_, tools))
  let output =
    json.object([
      #("content", json.string(completion.content)),
      #("reasoning", json.string(completion.reasoning)),
      #("tool_calls", calls),
      #("cut", json.bool(completion.cut)),
    ])
  Ok(domain.Answer(
    model: completion.model,
    output: json.to_string(output),
    input_tokens: completion.input_tokens,
    output_tokens: completion.output_tokens,
  ))
}

/// The name of the declared tool, not the one of the wire.
fn output_call_json(call: input.ToolCall, tools: List(input.Tool)) -> Json {
  let name =
    list.find(tools, fn(tool) { input.wire_name(tool.name) == call.name })
    |> result.map(fn(tool) { tool.name })
    |> result.unwrap(call.name)
  json.object([
    #("id", json.string(call.id)),
    #("name", json.string(name)),
    #("arguments", json.string(call.arguments)),
  ])
}

/// Exactly one choice. A reply without token counts keeps the maximum counted:
/// the counts are then 0.
fn completion_decoder() -> Decoder(Completion) {
  let no_choice = #(#("", "", []), False)
  use model <- decode.field("model", decode.string)
  use choices <- decode.field("choices", decode.list(choice_decoder()))
  use usage <- decode.optional_field(
    "usage",
    None,
    decode.optional(usage_decoder()),
  )
  let #(input_tokens, output_tokens) = option.unwrap(usage, #(0, 0))
  let #(#(content, reasoning, calls), cut) = case choices {
    [choice] -> choice
    _ -> no_choice
  }
  let completion =
    Completion(
      model:,
      content:,
      reasoning:,
      calls:,
      cut:,
      input_tokens:,
      output_tokens:,
    )
  case choices {
    [_] -> decode.success(completion)
    _ -> decode.failure(completion, "one choice")
  }
}

/// The message, and whether the output limit cut it.
fn choice_decoder() -> Decoder(#(#(String, String, List(input.ToolCall)), Bool)) {
  use message <- decode.field("message", reply_decoder())
  use finish_reason <- decode.optional_field(
    "finish_reason",
    None,
    decode.optional(decode.string),
  )
  decode.success(#(message, finish_reason == Some("length")))
}

fn reply_decoder() -> Decoder(#(String, String, List(input.ToolCall))) {
  use content <- decode.optional_field(
    "content",
    None,
    decode.optional(decode.string),
  )
  use reasoning <- decode.optional_field(
    "reasoning_content",
    None,
    decode.optional(decode.string),
  )
  use calls <- decode.optional_field(
    "tool_calls",
    None,
    decode.optional(decode.list(reply_call_decoder())),
  )
  decode.success(#(
    option.unwrap(content, ""),
    option.unwrap(reasoning, ""),
    option.unwrap(calls, []),
  ))
}

fn reply_call_decoder() -> Decoder(input.ToolCall) {
  use id <- decode.field("id", decode.string)
  use name <- decode.subfield(["function", "name"], decode.string)
  use arguments <- decode.subfield(["function", "arguments"], decode.string)
  decode.success(input.ToolCall(id:, name:, arguments:))
}

fn usage_decoder() -> Decoder(#(Int, Int)) {
  use input_tokens <- decode.field("prompt_tokens", decode.int)
  use output_tokens <- decode.field("completion_tokens", decode.int)
  decode.success(#(input_tokens, output_tokens))
}

//// Ported from oh-my-pi (MIT, © Mario Zechner, Can Bölük,
//// Stencil Labs, Inc.):
//// packages/agent/src/agent-loop.ts, commit 268d05b.
////
//// Rules about calls: pairing, unique ids, batches and their results. Pure.

import agent_loop/ports
import agent_loop/run_turn/domain
import agent_loop/tools
import gleam/dict
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/set.{type Set}
import gleam/string

/// The transcript without the marks about calls.
pub fn messages(entries: List(domain.Entry)) -> List(ports.Message) {
  list.filter_map(entries, fn(entry) {
    case entry {
      domain.Said(message) -> Ok(message)
      domain.Dispatched(_) | domain.Held(_) -> Error(Nil)
    }
  })
}

/// Messages as a model accepts them: the results of an answer directly follow
/// it. The journal may hold a user message that came while a call waited.
pub fn paired(messages: List(ports.Message)) -> List(ports.Message) {
  case messages {
    [] -> []
    [message, ..rest] ->
      case message {
        ports.Assistant(tool_calls: calls, ..) -> {
          let #(results, others) = list.partition(rest, answers(_, calls))
          [message, ..list.append(results, paired(others))]
        }
        ports.System(_) | ports.User(_) | ports.ToolResult(..) -> [
          message,
          ..paired(rest)
        ]
      }
  }
}

fn answers(message: ports.Message, calls: List(ports.ToolCall)) -> Bool {
  case message {
    ports.ToolResult(call_id, ..) ->
      list.any(calls, fn(call) { call.id == call_id })
    ports.System(_) | ports.User(_) | ports.Assistant(..) -> False
  }
}

/// Calls that were started and not handed back as held.
pub fn started(entries: List(domain.Entry)) -> List(String) {
  list.fold(entries, [], fn(ids, entry) {
    case entry {
      domain.Dispatched(call_id) -> [call_id, ..ids]
      domain.Held(call_id) -> list.filter(ids, fn(id) { id != call_id })
      domain.Said(_) -> ids
    }
  })
}

/// How many model answers the turn has used of its limit.
pub fn assistant_count(messages: List(ports.Message)) -> Int {
  list.fold(messages, 0, fn(count, message) {
    case message {
      ports.Assistant(..) -> count + 1
      ports.System(_) | ports.User(_) | ports.ToolResult(..) -> count
    }
  })
}

/// Cut replies without calls at the end of the transcript, with no other reply
/// between them.
pub fn cut_replies(messages: List(ports.Message)) -> Int {
  cut_replies_loop(messages, 0)
}

fn cut_replies_loop(messages: List(ports.Message), count: Int) -> Int {
  case messages {
    [] -> count
    [ports.Assistant(tool_calls: [], ..), ports.User(text), ..rest]
      if text == domain.cut_reply_text
    -> cut_replies_loop(rest, count + 1)
    [ports.Assistant(..), ..rest] -> cut_replies_loop(rest, 0)
    [ports.System(_), ..rest]
    | [ports.User(_), ..rest]
    | [ports.ToolResult(..), ..rest] -> cut_replies_loop(rest, count)
  }
}

/// The ids of all calls that the model has made in these messages.
pub fn call_ids(messages: List(ports.Message)) -> List(String) {
  list.filter_map(messages, fn(message) {
    case message {
      ports.Assistant(tool_calls: calls, ..) ->
        Ok(list.map(calls, fn(call) { call.id }))
      ports.System(_) | ports.User(_) | ports.ToolResult(..) -> Error(Nil)
    }
  })
  |> list.flatten
}

/// Calls of the last assistant reply that have no result yet.
pub fn pending(messages: List(ports.Message)) -> List(ports.ToolCall) {
  let answered =
    list.filter_map(messages, fn(message) {
      case message {
        ports.ToolResult(call_id, ..) -> Ok(call_id)
        ports.System(_) | ports.User(_) | ports.Assistant(..) -> Error(Nil)
      }
    })
  last_calls(messages)
  |> list.filter(fn(call) { !list.contains(answered, call.id) })
}

/// The reply text when the transcript ends with an assistant reply without calls.
pub fn ended(messages: List(ports.Message)) -> Option(String) {
  case list.last(messages) {
    Ok(ports.Assistant(text:, tool_calls: [], ..)) -> Some(text)
    Ok(ports.Assistant(..))
    | Ok(ports.System(_))
    | Ok(ports.User(_))
    | Ok(ports.ToolResult(..))
    | Error(Nil) -> None
  }
}

/// The calls of the last assistant reply; none without such a reply.
fn last_calls(messages: List(ports.Message)) -> List(ports.ToolCall) {
  list.reverse(messages)
  |> list.find_map(fn(message) {
    case message {
      ports.Assistant(tool_calls: calls, ..) -> Ok(calls)
      ports.System(_) | ports.User(_) | ports.ToolResult(..) -> Error(Nil)
    }
  })
  |> result.unwrap([])
}

/// Rename ids that repeat a reply, another call of this reply or a dispatched
/// call. Empty ids get minted.
pub fn unique_calls(
  calls: List(ports.ToolCall),
  taken: List(String),
) -> List(ports.ToolCall) {
  unique_calls_loop(calls, taken)
}

fn unique_calls_loop(
  calls: List(ports.ToolCall),
  taken: List(String),
) -> List(ports.ToolCall) {
  case calls {
    [] -> []
    [call, ..rest] -> {
      let id = unique_id(call.id, taken)
      [
        ports.ToolCall(id, call.name, call.arguments),
        ..unique_calls_loop(rest, [id, ..taken])
      ]
    }
  }
}

fn unique_id(id: String, taken: List(String)) -> String {
  case string.trim(id) {
    "" -> minted_id(taken, 1)
    clean ->
      case list.contains(taken, clean) {
        False -> clean
        True -> duplicate_id(clean, taken, 1)
      }
  }
}

fn duplicate_id(base: String, taken: List(String), suffix: Int) -> String {
  let candidate = base <> "_dup" <> int.to_string(suffix)
  case list.contains(taken, candidate) {
    True -> duplicate_id(base, taken, suffix + 1)
    False -> candidate
  }
}

fn minted_id(taken: List(String), number: Int) -> String {
  let candidate = "call_" <> int.to_string(number)
  case list.contains(taken, candidate) {
    True -> minted_id(taken, number + 1)
    False -> candidate
  }
}

/// Consecutive shared calls form one batch; every exclusive call is a batch of
/// one. An unknown tool counts as shared because it has no effect.
pub fn plan(
  calls: List(ports.ToolCall),
  tools: List(tools.Tool),
) -> List(List(ports.ToolCall)) {
  list.chunk(calls, fn(call) {
    case asks_exclusive(tools, call.name) {
      True -> Some(call.id)
      False -> None
    }
  })
}

fn asks_exclusive(tools: List(tools.Tool), name: String) -> Bool {
  case find_tool(tools, name) {
    Ok(tool) -> tool.mode != tools.Shared
    Error(_) -> False
  }
}

/// Includes calls that have since been held, unlike `started`.
pub fn dispatched(entries: List(domain.Entry)) -> Set(String) {
  list.fold(entries, set.new(), fn(ids, entry) {
    case entry {
      domain.Dispatched(id) -> set.insert(ids, id)
      domain.Said(_) | domain.Held(_) -> ids
    }
  })
}

/// Look up a prior dispatch only when its offered tool and executor support it.
pub fn is_recorded(
  tools: List(tools.Tool),
  call: ports.ToolCall,
  keyed: Option(domain.KeyedResume),
) -> Bool {
  case find_tool(tools, call.name) {
    Ok(tool) ->
      tool.mode == tools.Recorded
      || {
        tool.mode == tools.Exclusive
        && case keyed {
          Some(resume) -> resume.matches(call)
          None -> False
        }
      }
    Error(_) -> False
  }
}

/// Look up only durable, exclusive foreground dispatches from before this run.
pub fn with_recovery(
  ports: domain.Ports,
  marked: Set(String),
  started: List(String),
) -> domain.Ports {
  case ports.resume_keyed {
    None -> ports
    Some(resume) ->
      domain.Ports(..ports, execute: fn(batch: List(ports.ToolCall)) {
        case batch {
          [call] ->
            case set.contains(marked, call.id) && resume.matches(call) {
              True -> resume.run(call, list.contains(started, call.id))
              False -> ports.execute(batch)
            }
          _ -> ports.execute(batch)
        }
      })
  }
}

/// Why a call cannot run.
pub type InvalidCall {
  UnknownTool(name: String, available: List(String))
  /// They are not a JSON object.
  InvalidArguments
}

/// What the model reads instead of a result.
pub fn invalid_call_to_string(invalid: InvalidCall) -> String {
  case invalid {
    UnknownTool(name:, available:) -> unknown_tool_text(name, available)
    InvalidArguments -> domain.invalid_arguments_text
  }
}

/// The error names the tools that the model does have.
pub fn find_tool(
  tools: List(tools.Tool),
  name: String,
) -> Result(tools.Tool, InvalidCall) {
  list.find(tools, fn(tool) { tool.name == name })
  |> result.replace_error(UnknownTool(
    name:,
    available: list.map(tools, fn(tool) { tool.name }),
  ))
}

/// Whether a call can run. Invalid calls still get a result.
pub fn check_call(
  call: ports.ToolCall,
  tools: List(tools.Tool),
) -> Result(Nil, InvalidCall) {
  use _ <- result.try(find_tool(tools, call.name))
  case arguments_object(call.arguments) {
    True -> Ok(Nil)
    False -> Error(InvalidArguments)
  }
}

fn unknown_tool_text(name: String, available: List(String)) -> String {
  let available = case string.join(available, ", ") {
    "" -> "none"
    names -> names
  }
  "unknown tool \"" <> name <> "\"; available tools: " <> available
}

fn arguments_object(arguments: String) -> Bool {
  case json.parse(from: arguments, using: decode.dynamic) {
    Ok(value) -> {
      case decode.run(value, decode.dict(decode.string, decode.dynamic)) {
        Ok(_) -> True
        Error(_) -> False
      }
    }
    Error(_) -> False
  }
}

/// The calls that can run; the others get their result without running.
pub fn executable(
  calls: List(ports.ToolCall),
  tools: List(tools.Tool),
) -> List(ports.ToolCall) {
  list.filter_map(calls, fn(call) {
    use Nil <- result.map(check_call(call, tools))
    case call.name == "edit" && !tools.is_shared(tools, "read") {
      True -> ports.WithoutRead(call.id, call.name, call.arguments)
      False -> call
    }
  })
}

/// One entry per call, in call order: its result, or `Held` when it waits for a
/// person. A missing or aborted report is a result too; none fails the turn.
pub fn outcomes(
  calls: List(ports.ToolCall),
  tools: List(tools.Tool),
  reports: List(tools.ToolReport),
) -> List(domain.Entry) {
  let found = by_call(reports)
  list.map(calls, fn(call) {
    let said = fn(content) {
      domain.Said(ports.ToolResult(call.id, content, None))
    }
    case check_call(call, tools) {
      Error(invalid) -> said(invalid_call_to_string(invalid))
      Ok(Nil) ->
        case dict.get(found, call.id) {
          Ok(tools.Returned(_, content)) -> said(content)
          Ok(tools.Showed(_, content, image)) ->
            domain.Said(ports.ToolResult(call.id, content, Some(image)))
          Ok(tools.Errored(_, message)) -> said(message)
          Ok(tools.Aborted(_)) -> said(domain.aborted_text)
          Ok(tools.NeedsHuman(_)) -> domain.Held(call.id)
          Error(_) -> said(domain.missing_report_text)
        }
    }
  })
}

/// Whether the calls that follow `batch` in its reply must not run: a change
/// failed or could not be made, or the outcome of a call is unknown.
pub fn stops_queue(
  batch: List(ports.ToolCall),
  tools: List(tools.Tool),
  reports: List(tools.ToolReport),
) -> Bool {
  let found = by_call(reports)
  list.any(batch, fn(call) {
    let change = asks_exclusive(tools, call.name)
    case check_call(call, tools) {
      Error(_) -> change
      Ok(Nil) ->
        case dict.get(found, call.id) {
          Ok(tools.Returned(..))
          | Ok(tools.Showed(..))
          | Ok(tools.NeedsHuman(_)) -> False
          Ok(tools.Errored(_, message)) -> change || domain.uncertain(message)
          Ok(tools.Aborted(_)) | Error(_) -> True
        }
    }
  })
}

fn by_call(
  reports: List(tools.ToolReport),
) -> dict.Dict(String, tools.ToolReport) {
  dict.from_list(list.map(reports, fn(report) { #(report.call_id, report) }))
}

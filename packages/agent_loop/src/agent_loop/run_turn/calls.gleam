//// Ported from oh-my-pi (MIT, © Mario Zechner, Can Bölük):
//// packages/agent/src/agent-loop.ts, commit 268d05b.
////
//// Rules about calls: pairing, unique ids, batches and their results. Pure.

import agent_loop/ports
import agent_loop/run_turn/domain
import gleam/dict
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string

pub fn messages(entries: List(domain.Entry)) -> List(ports.Message) {
  list.filter_map(entries, fn(entry) {
    case entry {
      domain.Said(message) -> Ok(message)
      domain.Dispatched(_) -> Error(Nil)
    }
  })
}

pub fn dispatched(entries: List(domain.Entry)) -> List(String) {
  list.filter_map(entries, fn(entry) {
    case entry {
      domain.Dispatched(call_id) -> Ok(call_id)
      domain.Said(_) -> Error(Nil)
    }
  })
}

pub fn assistant_count(messages: List(ports.Message)) -> Int {
  list.fold(messages, 0, fn(count, message) {
    case message {
      ports.Assistant(..) -> count + 1
      _ -> count
    }
  })
}

pub fn call_ids(messages: List(ports.Message)) -> List(String) {
  list.filter_map(messages, fn(message) {
    case message {
      ports.Assistant(_, calls) -> Ok(list.map(calls, fn(call) { call.id }))
      _ -> Error(Nil)
    }
  })
  |> list.flatten
}

/// Calls of the last assistant reply that have no result yet.
pub fn pending(messages: List(ports.Message)) -> List(ports.ToolCall) {
  let answered =
    list.filter_map(messages, fn(message) {
      case message {
        ports.ToolResult(call_id, _) -> Ok(call_id)
        _ -> Error(Nil)
      }
    })
  case last_assistant(messages) {
    Ok(ports.Assistant(_, calls)) ->
      list.filter(calls, fn(call) { !list.contains(answered, call.id) })
    _ -> []
  }
}

/// The reply text when the transcript ends with an assistant reply without calls.
pub fn ended(messages: List(ports.Message)) -> Option(String) {
  case list.last(messages) {
    Ok(ports.Assistant(text, [])) -> Some(text)
    _ -> None
  }
}

pub fn last_text(messages: List(ports.Message)) -> String {
  case last_assistant(messages) {
    Ok(ports.Assistant(text, _)) -> text
    _ -> ""
  }
}

fn last_assistant(messages: List(ports.Message)) -> Result(ports.Message, Nil) {
  list.reverse(messages)
  |> list.find(fn(message) {
    case message {
      ports.Assistant(..) -> True
      _ -> False
    }
  })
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
      [ports.ToolCall(..call, id: id), ..unique_calls_loop(rest, [id, ..taken])]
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
  tools: List(domain.Tool),
) -> List(domain.Batch) {
  plan_loop(calls, tools, [], [])
}

fn plan_loop(
  calls: List(ports.ToolCall),
  tools: List(domain.Tool),
  shared: List(ports.ToolCall),
  batches: List(domain.Batch),
) -> List(domain.Batch) {
  case calls {
    [] -> list.reverse(finish_shared(shared, batches))
    [call, ..rest] ->
      case asks_exclusive(tools, call.name) {
        True ->
          plan_loop(rest, tools, [], [
            domain.ExclusiveCall(call),
            ..finish_shared(shared, batches)
          ])
        False -> plan_loop(rest, tools, [call, ..shared], batches)
      }
  }
}

fn finish_shared(
  shared: List(ports.ToolCall),
  batches: List(domain.Batch),
) -> List(domain.Batch) {
  case shared {
    [] -> batches
    _ -> [domain.SharedCalls(list.reverse(shared)), ..batches]
  }
}

fn asks_exclusive(tools: List(domain.Tool), name: String) -> Bool {
  case find_tool(tools, name) {
    Ok(tool) -> tool.mode == domain.Exclusive
    Error(_) -> False
  }
}

pub fn find_tool(
  tools: List(domain.Tool),
  name: String,
) -> Result(domain.Tool, Nil) {
  list.find(tools, fn(tool) { tool.name == name })
}

pub fn flatten(batches: List(domain.Batch)) -> List(ports.ToolCall) {
  list.filter_map(batches, fn(batch) {
    case batch {
      domain.SharedCalls(calls) -> Ok(calls)
      domain.ExclusiveCall(call) -> Ok([call])
    }
  })
  |> list.flatten
}

/// Why a call cannot run, or that it can. Invalid calls still get a result.
pub fn tool_problem(
  call: ports.ToolCall,
  tools: List(domain.Tool),
) -> Option(String) {
  case find_tool(tools, call.name) {
    Error(_) -> Some(unknown_tool_text(call.name, tools))
    Ok(_) ->
      case arguments_object(call.arguments) {
        True -> None
        False -> Some(domain.invalid_arguments_text)
      }
  }
}

fn unknown_tool_text(name: String, tools: List(domain.Tool)) -> String {
  let names = list.map(tools, fn(tool) { tool.name }) |> string.join(", ")
  let available = case names {
    "" -> "none"
    _ -> names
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

pub fn executable(
  calls: List(ports.ToolCall),
  tools: List(domain.Tool),
) -> List(ports.ToolCall) {
  list.filter(calls, fn(call) { tool_problem(call, tools) == None })
}

/// One tool result per call, in call order. A missing or aborted report is a
/// result too; none of them fails the turn.
pub fn results(
  calls: List(ports.ToolCall),
  tools: List(domain.Tool),
  reports: List(domain.ToolReport),
) -> List(ports.Message) {
  let found =
    dict.from_list(
      list.map(reports, fn(report) { #(report_call_id(report), report) }),
    )
  list.map(calls, fn(call) {
    ports.ToolResult(call.id, content_for(call, tools, found))
  })
}

pub fn content_for_call(
  call: ports.ToolCall,
  tools: List(domain.Tool),
  reports: List(domain.ToolReport),
) -> String {
  let found =
    dict.from_list(
      list.map(reports, fn(report) { #(report_call_id(report), report) }),
    )
  content_for(call, tools, found)
}

fn content_for(
  call: ports.ToolCall,
  tools: List(domain.Tool),
  found: dict.Dict(String, domain.ToolReport),
) -> String {
  case tool_problem(call, tools) {
    Some(problem) -> problem
    None ->
      case dict.get(found, call.id) {
        Ok(report) -> report_text(report)
        Error(_) -> domain.missing_report_text
      }
  }
}

fn report_call_id(report: domain.ToolReport) -> String {
  case report {
    domain.Returned(call_id, _) -> call_id
    domain.Errored(call_id, _) -> call_id
    domain.Aborted(call_id) -> call_id
  }
}

fn report_text(report: domain.ToolReport) -> String {
  case report {
    domain.Returned(_, content) -> content
    domain.Errored(_, message) -> message
    domain.Aborted(_) -> domain.aborted_text
  }
}

//// Ported from oh-my-pi (MIT, © Mario Zechner, Can Bölük,
//// Stencil Labs, Inc.):
//// packages/agent/src/agent-loop.ts, commit 268d05b.
////
//// Recording fake ports and a cell for scripts. Tests only.

import agent_loop/ports
import agent_loop/run_turn/domain
import agent_loop/run_turn/handler
import agent_loop/tools
import gleam/dict
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{None}

pub const read_tool = "read"

pub const write_tool = "write"

pub type Script {
  Script(
    entries: List(domain.Entry),
    replies: dict.Dict(Int, Result(domain.Completion, ports.PortError)),
    fail_record: fn(List(domain.Entry)) -> Bool,
    reports: fn(List(ports.ToolCall)) -> List(tools.ToolReport),
    control: fn() -> domain.Control,
    steering: fn() -> Result(List(#(Int, String)), ports.PortError),
    steer_policy: domain.SteerPolicy,
    config: domain.Config,
  )
}

pub type Log {
  Requested(domain.ModelRequest)
  Recorded(Int, List(domain.Entry), List(#(Int, String)))
  Executed(List(ports.ToolCall))
  Controlled(domain.Control)
  SteeringRead
}

pub fn start(text: String) -> List(domain.Entry) {
  [
    domain.Said(ports.System("You are a test agent.")),
    domain.Said(ports.User(text)),
  ]
}

pub fn tools() -> List(tools.Tool) {
  [
    tools.Tool(
      name: read_tool,
      description: "Read a file.",
      parameters: json.object([]),
      mode: tools.Shared,
    ),
    tools.Tool(
      name: write_tool,
      description: "Write a file.",
      parameters: json.object([]),
      mode: tools.Exclusive,
    ),
  ]
}

pub fn config(limit: Int) -> domain.Config {
  domain.Config(
    tools: tools(),
    request_limit: limit,
    context_window: 100_000,
    max_output_tokens: 1024,
  )
}

pub fn base(entries: List(domain.Entry)) -> Script {
  Script(
    entries: entries,
    replies: dict.new(),
    fail_record: fn(_) { False },
    reports: fn(calls) {
      list.map(calls, fn(call) {
        tools.Returned(call.id, "result:" <> call.name)
      })
    },
    control: fn() { domain.Continue },
    steering: fn() { Ok([]) },
    steer_policy: domain.SkipBatches,
    config: config(5),
  )
}

pub fn completion(
  text: String,
  calls: List(ports.ToolCall),
  finish: domain.Finish,
) -> domain.Completion {
  domain.Completion(text:, reasoning: "", tool_calls: calls, finish:)
}

pub fn stop(text: String) -> domain.Completion {
  completion(text, [], domain.Stop)
}

pub fn call(id: String, name: String, arguments: String) -> ports.ToolCall {
  ports.ToolCall(id:, name:, arguments:)
}

pub fn read_call(id: String) -> ports.ToolCall {
  call(id, read_tool, "{}")
}

pub fn write_call(id: String) -> ports.ToolCall {
  call(id, write_tool, "{}")
}

pub fn assistant(text: String, calls: List(ports.ToolCall)) -> domain.Entry {
  domain.Said(ports.Assistant(text, "", calls))
}

pub fn result(call_id: String, content: String) -> domain.Entry {
  domain.Said(ports.ToolResult(call_id, content, None))
}

pub fn run(script: Script) -> #(domain.RunResult, List(Log)) {
  let log = process.new_subject()
  let ports = recording_ports(log, script)
  let result = handler.run(ports, script.config, script.entries)
  #(result, drain(log))
}

fn recording_ports(log: process.Subject(Log), script: Script) -> domain.Ports {
  domain.Ports(
    complete: fn(request) {
      process.send(log, Requested(request))
      case dict.get(script.replies, request.number) {
        Ok(response) -> response
        Error(_) -> Error(ports.Denied("no scripted reply"))
      }
    },
    record: fn(position, entries, corrections) {
      case script.fail_record(entries) {
        True -> Error(ports.Unavailable)
        False -> {
          process.send(log, Recorded(position, entries, corrections))
          Ok(Nil)
        }
      }
    },
    execute: fn(calls) {
      process.send(log, Executed(calls))
      script.reports(calls)
    },
    resume_keyed: None,
    control: fn() {
      let value = script.control()
      process.send(log, Controlled(value))
      value
    },
    steering: fn() {
      process.send(log, SteeringRead)
      script.steering()
    },
    steer_policy: script.steer_policy,
  )
}

pub fn drain(subject: process.Subject(a)) -> List(a) {
  drain_loop(subject, [])
}

fn drain_loop(subject: process.Subject(a), collected: List(a)) -> List(a) {
  case process.receive(subject, 0) {
    Ok(item) -> drain_loop(subject, [item, ..collected])
    Error(_) -> list.reverse(collected)
  }
}

pub fn requested(logs: List(Log)) -> List(domain.ModelRequest) {
  list.filter_map(logs, fn(entry) {
    case entry {
      Requested(request) -> Ok(request)
      Recorded(..) | Executed(_) | Controlled(_) | SteeringRead -> Error(Nil)
    }
  })
}

pub fn recorded(logs: List(Log)) -> List(List(domain.Entry)) {
  list.filter_map(logs, fn(entry) {
    case entry {
      Recorded(_, entries, _) -> Ok(entries)
      Requested(_) | Executed(_) | Controlled(_) | SteeringRead -> Error(Nil)
    }
  })
}

pub fn executed(logs: List(Log)) -> List(List(ports.ToolCall)) {
  list.filter_map(logs, fn(entry) {
    case entry {
      Executed(calls) -> Ok(calls)
      Requested(_) | Recorded(..) | Controlled(_) | SteeringRead -> Error(Nil)
    }
  })
}

pub fn controlled(logs: List(Log)) -> List(domain.Control) {
  list.filter_map(logs, fn(entry) {
    case entry {
      Controlled(control) -> Ok(control)
      Requested(_) | Recorded(..) | Executed(_) | SteeringRead -> Error(Nil)
    }
  })
}

pub fn results(entries: List(domain.Entry)) -> List(#(String, String)) {
  list.filter_map(entries, fn(entry) {
    case entry {
      domain.Said(ports.ToolResult(call_id, content, None)) ->
        Ok(#(call_id, content))
      domain.Said(ports.System(_))
      | domain.Said(ports.User(_))
      | domain.Said(ports.Assistant(..))
      | domain.Said(ports.ToolResult(..))
      | domain.Dispatched(_)
      | domain.Held(_) -> Error(Nil)
    }
  })
}

pub fn contents_for(
  entries: List(domain.Entry),
  call_id: String,
) -> List(String) {
  list.filter_map(results(entries), fn(pair) {
    case pair.0 == call_id {
      True -> Ok(pair.1)
      False -> Error(Nil)
    }
  })
}

pub fn has_dispatched(entries: List(domain.Entry), call_id: String) -> Bool {
  list.any(entries, fn(entry) {
    case entry {
      domain.Dispatched(id) -> id == call_id
      domain.Said(_) | domain.Held(_) -> False
    }
  })
}

pub fn assistant_calls(entries: List(domain.Entry)) -> List(ports.ToolCall) {
  list.filter_map(entries, fn(entry) {
    case entry {
      domain.Said(ports.Assistant(tool_calls: calls, ..)) -> Ok(calls)
      domain.Said(ports.System(_))
      | domain.Said(ports.User(_))
      | domain.Said(ports.ToolResult(..))
      | domain.Dispatched(_)
      | domain.Held(_) -> Error(Nil)
    }
  })
  |> list.flatten
}

/// A synchronous mutable cell, because the scripts change between boundaries.
pub type Cell(a) {
  Cell(get: fn() -> a, set: fn(a) -> Nil)
}

type CellCommand(a) {
  GetCell(reply: process.Subject(a))
  SetCell(value: a, reply: process.Subject(Nil))
}

pub fn cell(initial: a) -> Cell(a) {
  let name = process.new_name("run-turn-cell")
  let ready = process.new_subject()
  process.spawn_unlinked(fn() {
    let registered = process.register(process.self(), name)
    process.send(ready, Nil)
    case registered {
      Ok(Nil) -> serve(process.named_subject(name), initial)
      Error(Nil) -> Nil
    }
  })
  process.receive_forever(ready)
  let subject = process.named_subject(name)
  Cell(get: fn() { process.call(subject, 1000, GetCell) }, set: fn(value) {
    process.call(subject, 1000, SetCell(value, _))
  })
}

fn serve(subject: process.Subject(CellCommand(a)), state: a) -> Nil {
  case process.receive(subject, 1000) {
    Ok(GetCell(reply)) -> {
      process.send(reply, state)
      serve(subject, state)
    }
    Ok(SetCell(value, reply)) -> {
      process.send(reply, Nil)
      serve(subject, value)
    }
    Error(_) -> serve(subject, state)
  }
}

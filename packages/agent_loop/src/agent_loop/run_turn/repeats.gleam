//// Count only dispatched reads with a known result. A dispatch that could
//// change anything invalidates every count, even if its result is lost.

import agent_loop/ports
import agent_loop/run_turn/domain
import agent_loop/tools
import gleam/bool
import gleam/dict.{type Dict}
import gleam/list
import gleam/option.{type Option, Some}
import gleam/result
import gleam/set.{type Set}
import gleam/string

const notice =
  "\n[This read repeats the same arguments. Use the result or try a different query.]"

type Key =
  #(String, String)

pub type History {
  History(
    tools: List(tools.Tool),
    search: Option(String),
    asked: Dict(String, ports.ToolCall),
    started: Dict(String, Key),
    counts: Dict(Key, Int),
    repeated: Set(String),
  )
}

pub fn restore(
  entries: List(domain.Entry),
  tools: List(tools.Tool),
  search: Option(String),
) -> History {
  let empty =
    History(tools, search, dict.new(), dict.new(), dict.new(), set.new())
  list.fold(entries, empty, observe)
}

/// Only annotate results still present in this copy. A turn gives each call
/// its own id, even if the model reused one.
pub fn for_model(
  messages: List(ports.Message),
  repeated: Set(String),
) -> List(ports.Message) {
  use <- bool.guard(set.size(repeated) == 0, messages)
  use message <- list.map(messages)
  case message {
    ports.ToolResult(id, content, image) ->
      case set.contains(repeated, id) && !string.ends_with(content, notice) {
        True -> ports.ToolResult(id, content <> notice, image)
        False -> message
      }
    ports.System(_) | ports.User(_) | ports.Assistant(..) -> message
  }
}

pub fn observe(history: History, entry: domain.Entry) -> History {
  case entry {
    domain.Said(ports.Assistant(tool_calls: calls, ..)) -> {
      let asked = dict.from_list(list.map(calls, fn(call) { #(call.id, call) }))
      History(..history, asked:, started: dict.new())
    }
    domain.Dispatched(id) -> {
      let key = {
        use call <- result.try(dict.get(history.asked, id))
        case
          history.search == Some(call.name)
          || tools.is_shared(history.tools, call.name)
        {
          True -> Ok(#(call.name, call.arguments))
          False -> Error(Nil)
        }
      }
      case key {
        Ok(key) ->
          History(..history, started: dict.insert(history.started, id, key))
        Error(_) -> History(..history, counts: dict.new())
      }
    }
    domain.Said(ports.ToolResult(id, content, _)) -> {
      case dict.get(history.started, id) {
        Ok(key) if content != domain.aborted_text -> {
          case domain.uncertain(content) {
            True -> history
            False -> {
              let count = result.unwrap(dict.get(history.counts, key), 0) + 1
              let counts = dict.insert(history.counts, key, count)
              let repeated = case count >= 3 {
                True -> set.insert(history.repeated, id)
                False -> history.repeated
              }
              History(..history, counts:, repeated:)
            }
          }
        }
        _ -> history
      }
    }
    domain.Held(id) ->
      History(..history, started: dict.delete(history.started, id))
    domain.Said(ports.System(_)) | domain.Said(ports.User(_)) -> history
  }
}

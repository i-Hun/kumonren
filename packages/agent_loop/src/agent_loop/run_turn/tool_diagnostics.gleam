//// Select transient diagnostics only while the prepared copy still shows
//// their batch and baseline. The overlay format needs unambiguous call IDs.

import agent_loop/ports.{type Message, Assistant, System, ToolResult, User}
import agent_loop/run_turn/domain.{type ModelRequest}
import gleam/list
import gleam/option.{type Option, None, Some}

pub fn select(
  request: ModelRequest,
  prepared: List(Message),
) -> List(#(String, String)) {
  case request.tool_diagnostics {
    [] -> []
    diagnostics ->
      case latest_batch(request.messages), latest_batch(prepared) {
        Some(#(expected, baseline)), Some(#(visible, shown))
          if expected == visible
        ->
          case users(baseline) == users(shown) {
            False -> []
            True ->
              list.filter(diagnostics, fn(diagnostic) {
                survives(baseline, prepared, shown, diagnostic.0)
              })
          }
        _, _ -> []
      }
  }
}

fn survives(
  baseline: List(Message),
  prepared: List(Message),
  shown: List(Message),
  call_id: String,
) -> Bool {
  case results(baseline, call_id), results(prepared, call_id) {
    [original], [copy] -> original == copy && list.contains(shown, copy)
    _, _ -> False
  }
}

fn latest_batch(messages: List(Message)) -> Option(#(Message, List(Message))) {
  let #(tail, before) =
    list.split_while(list.reverse(messages), fn(message) {
      case message {
        Assistant(..) -> False
        User(_) | System(_) | ToolResult(..) -> True
      }
    })
  case before {
    [reply, ..] -> Some(#(reply, tail))
    [] -> None
  }
}

fn users(messages: List(Message)) -> List(String) {
  list.filter_map(messages, fn(message) {
    case message {
      User(text) -> Ok(text)
      Assistant(..) | System(_) | ToolResult(..) -> Error(Nil)
    }
  })
}

fn results(messages: List(Message), id: String) -> List(Message) {
  list.filter(messages, fn(message) {
    case message {
      ToolResult(call_id:, ..) -> call_id == id
      Assistant(..) | System(_) | User(_) -> False
    }
  })
}

//// Slice: the task of comparing two reports. The turn loop runs it; here is
//// what is its own: which report a call may read, and which answer is good.

import agent_loop/compare_reports/output
import agent_loop/domain
import agent_loop/ports
import gleam/bit_array
import gleam/dict
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/result

/// The report that the call asks for, or what to tell the model.
pub fn requested(
  task: domain.Task,
  call: ports.ToolCall,
) -> Result(String, String) {
  case read_report(call.arguments) {
    Error(Nil) -> Error("error: the only argument is \"report\", a name")
    Ok(report) if report == task.report_a || report == task.report_b ->
      Ok(report)
    Ok(_) ->
      Error(
        "error: unknown report; the task has "
        <> task.report_a
        <> " and "
        <> task.report_b,
      )
  }
}

/// Checks the final text. `messages` are those of the whole turn, not the
/// working copy of the model.
pub fn handle(
  task: domain.Task,
  messages: List(ports.Message),
  text: String,
) -> Result(domain.Answer, domain.Refusal) {
  let read = read_reports(task, messages)
  case list.contains(read, task.report_a), list.contains(read, task.report_b) {
    True, True -> {
      use answer <- result.try(output.parse(text, task))
      use Nil <- result.map(domain.check(answer))
      answer
    }
    _, _ -> Error(domain.ReportsNotRead)
  }
}

/// A report is a JSON object. A refused or interrupted read left a sentence.
fn read_reports(
  task: domain.Task,
  messages: List(ports.Message),
) -> List(String) {
  let #(_, read) =
    list.fold(messages, #([], []), fn(state, message) {
      let #(calls, read) = state
      case message {
        ports.Assistant(tool_calls: calls, ..) -> #(calls, read)
        ports.ToolResult(call_id, "{" <> _, _) -> #(
          calls,
          list.find(calls, fn(call: ports.ToolCall) { call.id == call_id })
            |> result.try(fn(call) {
              case call.name == domain.read_tool {
                True -> requested(task, call) |> result.replace_error(Nil)
                False -> Error(Nil)
              }
            })
            |> result.map(fn(report) { [report, ..read] })
            |> result.unwrap(read),
        )
        ports.System(_) | ports.User(_) | ports.ToolResult(..) -> state
      }
    })
  read
}

fn read_report(arguments: String) -> Result(String, Nil) {
  case
    bit_array.byte_size(bit_array.from_string(arguments))
    > domain.arguments_byte_limit
  {
    True -> Error(Nil)
    False -> parse_arguments(arguments)
  }
}

fn parse_arguments(arguments: String) -> Result(String, Nil) {
  let fields = decode.dict(decode.string, decode.string)
  case json.parse(from: arguments, using: fields) {
    Ok(fields) ->
      case dict.to_list(fields) {
        [#("report", report)] -> Ok(report)
        _ -> Error(Nil)
      }
    Error(_) -> Error(Nil)
  }
}

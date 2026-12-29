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

/// Why a call asks for no report of the task.
pub type InvalidRequest {
  ArgumentsTooLong(bytes: Int)
  UnreadableArguments(json.DecodeError)
  /// There are others than `report`, or none.
  OtherArguments
  UnknownReport(report: String, task: domain.Task)
}

/// What to tell the model.
pub fn invalid_request_to_string(invalid: InvalidRequest) -> String {
  case invalid {
    ArgumentsTooLong(_) | UnreadableArguments(_) | OtherArguments ->
      "error: the only argument is \"report\", a name"
    UnknownReport(task:, ..) ->
      "error: unknown report; the task has "
      <> task.report_a
      <> " and "
      <> task.report_b
  }
}

/// The report that the call asks for.
pub fn requested(
  task: domain.Task,
  call: ports.ToolCall,
) -> Result(String, InvalidRequest) {
  use report <- result.try(read_report(call.arguments))
  case report == task.report_a || report == task.report_b {
    True -> Ok(report)
    False -> Error(UnknownReport(report:, task:))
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

fn read_report(arguments: String) -> Result(String, InvalidRequest) {
  case bit_array.byte_size(bit_array.from_string(arguments)) {
    bytes if bytes > domain.arguments_byte_limit ->
      Error(ArgumentsTooLong(bytes:))
    _ -> parse_arguments(arguments)
  }
}

fn parse_arguments(arguments: String) -> Result(String, InvalidRequest) {
  let fields = decode.dict(decode.string, decode.string)
  use fields <- result.try(
    json.parse(from: arguments, using: fields)
    |> result.map_error(UnreadableArguments),
  )
  case dict.to_list(fields) {
    [#("report", report)] -> Ok(report)
    _ -> Error(OtherArguments)
  }
}

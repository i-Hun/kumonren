//// The loop: ask the model, read the reports it asks for, check the answer.

import agent_loop/compare_reports/output
import agent_loop/compare_reports/prompt
import agent_loop/domain
import agent_loop/ports
import gleam/bit_array
import gleam/dict
import gleam/dynamic/decode
import gleam/json
import gleam/list

pub type Failure {
  /// The turn failed and the hub knows it.
  Refused(domain.Refusal)
  /// `finish` was not confirmed; the state of the turn in the hub may be
  /// unknown.
  NotFinished(ports.PortError)
}

pub fn handle(
  ports: ports.Ports,
  task: domain.Task,
  request_limit limit: Int,
) -> Result(domain.Answer, Failure) {
  loop(
    ports,
    task,
    limit,
    1,
    prompt.messages(task),
    [task.report_a, task.report_b],
    [],
  )
}

fn loop(
  ports ports: ports.Ports,
  task task: domain.Task,
  limit limit: Int,
  number number: Int,
  messages messages: List(ports.Message),
  unread unread: List(String),
  read read: List(String),
) -> Result(domain.Answer, Failure) {
  let request =
    ports.Request(number: number, messages: messages, tools: [prompt.tool(task)])
  case ports.complete(request) {
    Error(ports.Unavailable) -> refuse(ports, domain.ModelUnavailable)
    Error(ports.Denied(code)) -> refuse(ports, domain.ModelDenied(code))
    Ok(reply) ->
      advance(ports, task, limit, number, messages, unread, read, reply)
  }
}

fn advance(
  ports ports: ports.Ports,
  task task: domain.Task,
  limit limit: Int,
  number number: Int,
  messages messages: List(ports.Message),
  unread unread: List(String),
  read read: List(String),
  reply reply: ports.Reply,
) -> Result(domain.Answer, Failure) {
  case reply.tool_calls {
    [] ->
      case unread {
        [] -> final_answer(ports, task, reply.text)
        _ -> refuse(ports, domain.ReportsNotRead)
      }
    calls ->
      case plan_calls(calls, unread, read, task, []) {
        Error(refusal) -> refuse(ports, refusal)
        Ok(reads) ->
          case number >= limit {
            True -> refuse(ports, domain.TooManyRequests)
            False ->
              execute(
                ports,
                task,
                limit,
                number,
                messages,
                unread,
                read,
                reply,
                reads,
              )
          }
      }
  }
}

fn final_answer(
  ports ports: ports.Ports,
  task task: domain.Task,
  text text: String,
) -> Result(domain.Answer, Failure) {
  case output.parse(text, task) {
    Error(refusal) -> refuse(ports, refusal)
    Ok(answer) ->
      case domain.check(answer) {
        Error(refusal) -> refuse(ports, refusal)
        Ok(Nil) -> deliver(ports, answer)
      }
  }
}

fn execute(
  ports ports: ports.Ports,
  task task: domain.Task,
  limit limit: Int,
  number number: Int,
  messages messages: List(ports.Message),
  unread unread: List(String),
  read read: List(String),
  reply reply: ports.Reply,
  reads reads: List(#(String, String)),
) -> Result(domain.Answer, Failure) {
  case call_tool_all(ports, reads) {
    Error(error) -> tool_refusal(ports, error)
    Ok(results) -> {
      let assistant = [ports.Assistant(reply.text, reply.tool_calls)]
      let tool_results =
        list.map(results, fn(result) { ports.ToolResult(result.0, result.1) })
      let next_messages =
        messages
        |> list.append(assistant)
        |> list.append(tool_results)
      let reports = list.map(reads, fn(entry) { entry.1 })
      let next_unread =
        list.filter(unread, fn(report) { !list.contains(reports, report) })
      let next_read = list.append(read, reports)
      loop(
        ports,
        task,
        limit,
        number + 1,
        next_messages,
        next_unread,
        next_read,
      )
    }
  }
}

fn plan_calls(
  calls: List(ports.ToolCall),
  unread: List(String),
  read: List(String),
  task: domain.Task,
  planned: List(String),
) -> Result(List(#(String, String)), domain.Refusal) {
  case calls {
    [] -> Ok([])
    [call, ..rest] ->
      case call.name == domain.read_tool {
        False -> Error(domain.UnknownTool)
        True ->
          case read_report(call.arguments) {
            Error(_) -> Error(domain.InvalidToolArguments)
            Ok(report) ->
              case unread == [] {
                True -> Error(domain.ExtraToolCall)
                False ->
                  case
                    list.contains(read, report)
                    || list.contains(planned, report)
                  {
                    True -> Error(domain.RepeatedRead)
                    False ->
                      case report == task.report_a || report == task.report_b {
                        False -> Error(domain.UnknownReport)
                        True ->
                          case
                            plan_calls(
                              rest,
                              remove_report(unread, report),
                              read,
                              task,
                              [report, ..planned],
                            )
                          {
                            Error(refusal) -> Error(refusal)
                            Ok(entries) -> Ok([#(call.id, report), ..entries])
                          }
                      }
                  }
              }
          }
      }
  }
}

fn remove_report(unread: List(String), report: String) -> List(String) {
  list.filter(unread, fn(item) { item != report })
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
  case
    json.parse(
      from: arguments,
      using: decode.dict(decode.string, decode.dynamic),
    )
  {
    Ok(fields) ->
      case dict.size(fields) == 1 && dict.has_key(fields, "report") {
        False -> Error(Nil)
        True ->
          case dict.get(fields, "report") {
            Error(_) -> Error(Nil)
            Ok(value) ->
              case decode.run(value, decode.string) {
                Ok(report) -> Ok(report)
                Error(_) -> Error(Nil)
              }
          }
      }
    Error(_) -> Error(Nil)
  }
}

fn call_tool_all(
  ports: ports.Ports,
  reads: List(#(String, String)),
) -> Result(List(#(String, String)), ports.PortError) {
  list.try_map(reads, fn(entry) {
    case
      ports.call_tool(ports.ReadRequest(
        call_id: entry.0,
        tool: domain.read_tool,
        report: entry.1,
      ))
    {
      Ok(content) -> Ok(#(entry.0, content))
      Error(error) -> Error(error)
    }
  })
}

fn tool_refusal(
  ports ports: ports.Ports,
  error error: ports.PortError,
) -> Result(domain.Answer, Failure) {
  case error {
    ports.Unavailable -> refuse(ports, domain.ToolUnavailable)
    ports.Denied(code) -> refuse(ports, domain.ToolDenied(code))
  }
}

fn deliver(
  ports ports: ports.Ports,
  answer answer: domain.Answer,
) -> Result(domain.Answer, Failure) {
  case ports.finish(ports.Answered(answer)) {
    Ok(Nil) -> Ok(answer)
    Error(error) -> Error(NotFinished(error))
  }
}

fn refuse(
  ports ports: ports.Ports,
  refusal refusal: domain.Refusal,
) -> Result(domain.Answer, Failure) {
  case ports.finish(ports.Failed(refusal)) {
    Ok(Nil) -> Error(Refused(refusal))
    Error(error) -> Error(NotFinished(error))
  }
}

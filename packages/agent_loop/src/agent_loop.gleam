//// Public entry of the agent loop. Other packages import only this file.

import agent_loop/compare_reports/handler
import agent_loop/domain
import agent_loop/ports
import agent_loop/wire

pub type Task =
  domain.Task

pub type Ports =
  ports.Ports

pub type Request =
  ports.Request

pub type Message =
  ports.Message

pub type Tool =
  ports.Tool

pub type ToolCall =
  ports.ToolCall

pub type Reply =
  ports.Reply

pub type ReadRequest =
  ports.ReadRequest

pub type PortError =
  ports.PortError

pub type Outcome =
  ports.Outcome

pub type Answer =
  domain.Answer

pub type Refusal =
  domain.Refusal

pub type Failure {
  /// The turn failed and the hub knows it.
  Refused(Refusal)
  /// `finish` was not confirmed; the state of the turn in the hub may be
  /// unknown.
  NotFinished(PortError)
}

pub fn task(report_a report_a: String, report_b report_b: String) -> Task {
  domain.Task(report_a:, report_b:)
}

pub fn ports(
  complete complete: fn(Request) -> Result(Reply, PortError),
  call_tool call_tool: fn(ReadRequest) -> Result(String, PortError),
  finish finish: fn(Outcome) -> Result(Nil, PortError),
) -> Ports {
  ports.Ports(complete:, call_tool:, finish:)
}

pub fn reply(
  text text: String,
  tool_calls tool_calls: List(ToolCall),
) -> Reply {
  ports.Reply(text:, tool_calls:)
}

pub fn tool_call(
  id id: String,
  name name: String,
  arguments arguments: String,
) -> ToolCall {
  ports.ToolCall(id:, name:, arguments:)
}

pub fn unavailable() -> PortError {
  ports.Unavailable
}

pub fn denied(code code: String) -> PortError {
  ports.Denied(code)
}

pub fn outcome(outcome: Outcome) -> Result(Answer, Refusal) {
  case outcome {
    ports.Answered(answer) -> Ok(answer)
    ports.Failed(refusal) -> Error(refusal)
  }
}

pub fn refusal_code(refusal: Refusal) -> String {
  domain.refusal_code(refusal)
}

pub fn messages_json(messages: List(Message)) -> String {
  wire.messages_json(messages)
}

pub fn tools_json(tools: List(Tool)) -> String {
  wire.tools_json(tools)
}

pub fn answer_json(answer: Answer) -> String {
  wire.answer_json(answer)
}

pub fn compare_reports(
  ports ports: Ports,
  task task: Task,
) -> Result(Answer, Failure) {
  case handler.handle(ports, task, domain.request_limit) {
    Ok(answer) -> Ok(answer)
    Error(handler.Refused(refusal)) -> Error(Refused(refusal))
    Error(handler.NotFinished(error)) -> Error(NotFinished(error))
  }
}

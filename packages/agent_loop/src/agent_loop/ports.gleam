//// What the loop needs from the outside: the model, the report hub and the
//// finish signal. The application connects adapters to these ports.

import agent_loop/domain
import gleam/json

pub type Message {
  System(text: String)
  User(text: String)
  Assistant(text: String, tool_calls: List(ToolCall))
  ToolResult(call_id: String, content: String)
}

pub type Tool {
  Tool(name: String, description: String, parameters: json.Json)
}

/// One model request. `number` runs from 1 inside one turn; the adapter builds
/// its idempotency key from it.
pub type Request {
  Request(number: Int, messages: List(Message), tools: List(Tool))
}

/// A call the model wrote. `arguments` is JSON text as the model wrote it.
pub type ToolCall {
  ToolCall(id: String, name: String, arguments: String)
}

pub type Reply {
  Reply(text: String, tool_calls: List(ToolCall))
}

/// A call after the loop validated it. The report is a name of a task report.
pub type ReadRequest {
  ReadRequest(call_id: String, tool: String, report: String)
}

pub type PortError {
  /// The outcome may be unknown. Repeat only with the same request key.
  Unavailable
  Denied(code: String)
}

pub type Outcome {
  Answered(domain.Answer)
  Failed(domain.Refusal)
}

pub type Ports {
  Ports(
    complete: fn(Request) -> Result(Reply, PortError),
    call_tool: fn(ReadRequest) -> Result(String, PortError),
    finish: fn(Outcome) -> Result(Nil, PortError),
  )
}

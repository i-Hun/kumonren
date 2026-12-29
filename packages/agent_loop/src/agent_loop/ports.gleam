//// What the slices exchange with the outside: messages, calls and failures.

import gleam/json
import gleam/option.{type Option}

/// One message of the transcript, as every model gets it.
pub type Message {
  System(text: String)
  User(text: String)
  /// `reasoning` is what the model thought before it answered, "" when it did
  /// not say. The next request has to give it back.
  Assistant(text: String, reasoning: String, tool_calls: List(ToolCall))
  /// `image` is the name of the image that the result shows; the hub keeps it.
  ToolResult(call_id: String, content: String, image: Option(String))
}

/// What a model is told about a tool. `parameters` is a JSON schema.
pub type Tool {
  Tool(name: String, description: String, parameters: json.Json)
}

/// A call the model wrote. `arguments` is JSON text as the model wrote it.
pub type ToolCall {
  ToolCall(id: String, name: String, arguments: String)
  /// Execution only: the turn did not offer the sandbox's shared read tool.
  WithoutRead(id: String, name: String, arguments: String)
}

/// Why a port gave no result.
pub type PortError {
  /// The outcome may be unknown. Repeat only with the same request key.
  Unavailable
  Denied(code: String)
}

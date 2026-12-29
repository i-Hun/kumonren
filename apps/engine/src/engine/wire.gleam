//// Shapes that the hub writes in more than one place.

import agent_loop.{type ToolCall}
import gleam/dynamic/decode.{type Decoder}

/// A call as the hub writes it, in a model answer and in the journal.
pub fn call_decoder() -> Decoder(ToolCall) {
  use id <- decode.field("id", decode.string)
  use name <- decode.field("name", decode.string)
  use arguments <- decode.field("arguments", decode.string)
  decode.success(agent_loop.tool_call(id:, name:, arguments:))
}

//// The `send` tool: the hub asks the person, sends at most once and keeps a
//// record of every call, so a call of it may always be asked again.

import agent_loop.{type PortError, type ToolCall, type ToolReport, type TurnTool}
import engine/hub_client.{type Send, type Turn}
import engine/tools
import gleam/dynamic/decode.{type Decoder}
import gleam/json
import gleam/list

const name = "send"

const unknown_text =
  "outcome unknown: the hub did not answer, so it may or may not have been sent. To try again make a new call: the person is asked again"

/// The tool, when the claim of the turn lists it.
pub fn offered(turn: Turn) -> List(TurnTool) {
  case list.contains(turn.tools, name) {
    True -> [tool()]
    False -> []
  }
}

fn tool() -> TurnTool {
  agent_loop.recorded_tool(
    name,
    "Send a text to the outside. A person sees it first and has to allow it.",
    json.object([
      #("type", json.string("object")),
      #(
        "properties",
        json.object([
          #("text", json.object([#("type", json.string("string"))])),
        ]),
      ),
      #("required", json.array(["text"], json.string)),
      #("additionalProperties", json.bool(False)),
    ]),
  )
}

/// Runs a call of `send`, and leaves any other to the agent.
pub fn run_or(
  send: Send,
  turn: Turn,
  call: ToolCall,
  otherwise: fn() -> ToolReport,
) -> ToolReport {
  case call.name == name {
    True -> ask(send, turn, call)
    False -> otherwise()
  }
}

type Answer {
  Waiting
  Done(content: String)
  /// The hub cannot tell whether the call reached the receiver.
  Unknown(content: String)
}

fn answer() -> Decoder(Answer) {
  use state <- decode.field("state", decode.string)
  case state {
    "waiting" -> decode.success(Waiting)
    _ -> {
      use content <- decode.field("content", decode.string)
      decode.success(case state {
        "unknown" -> Unknown(content)
        _ -> Done(content)
      })
    }
  }
}

/// A `waiting` call has no report yet: it needs a person.
fn ask(send: Send, turn: Turn, call: ToolCall) -> ToolReport {
  let body = [
    #("call_id", json.string(call.id)),
    #("tool", json.string(call.name)),
    #("arguments", json.string(call.arguments)),
  ]
  case
    hub_client.post(
      send,
      turn,
      "send",
      "send-" <> tools.digest(call.id),
      body,
      answer(),
    )
  {
    Ok(Waiting) -> agent_loop.needs_human(call.id)
    Ok(Done(content)) -> agent_loop.returned(call.id, content)
    Ok(Unknown(content)) -> agent_loop.errored(call.id, content)
    Error(error) ->
      case agent_loop.denied_code(error) {
        Ok(code) -> agent_loop.errored(call.id, "error: " <> code)
        Error(Nil) -> agent_loop.errored(call.id, unknown_text)
      }
  }
}

/// Tells the hub that the turn waits for a person, and ends the claim.
pub fn wait(send: Send, turn: Turn) -> Result(Nil, PortError) {
  hub_client.post(send, turn, "wait", "wait", [], decode.success(Nil))
}

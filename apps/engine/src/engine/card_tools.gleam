//// Tools of a card: what it waited for, and how the agent ends a card that it
//// cannot finish. A normal final answer means the card is done.

import agent_loop.{type PortError, type TurnTool}
import engine/hub_client.{type Send, type Turn, Call}
import gleam/bool
import gleam/dynamic/decode
import gleam/json.{type Json}
import gleam/list

const blocked_tool = "card_blocked"

/// Only a claim that could declare a block needs the Hub's decision. Ask once:
/// without a clear answer, another claim can continue from the journal.
pub fn result_blocked(send: Send, turn: Turn) -> Result(Bool, PortError) {
  use <- bool.guard(!list.contains(turn.tools, blocked_tool), Ok(False))
  Call(
    path: hub_client.path(turn, "pre-check"),
    token: turn.token,
    key: "pre-check",
    body: "{}",
    timeout_ms: hub_client.renew_period_ms(turn),
  )
  |> send
  |> hub_client.decode_reply(decode.at(["blocked"], decode.bool))
}

pub fn blocked(
  object: fn(List(#(String, String, String))) -> Json,
) -> #(String, fn(String) -> TurnTool) {
  #(blocked_tool, agent_loop.recorded_tool(
    _,
    "Say that you cannot finish the card of this turn, and why. The card is then blocked instead of done, and nothing that waits for it starts. Call it whenever the goal is not reached, also when you did part of it; then give your final answer with what you did.",
    object([#("reason", "string", "What stops you, in one or two sentences.")]),
  ))
}

/// The arguments of `read_prerequisite`.
pub fn prerequisite() -> Json {
  let property = fn(kind, description) {
    json.object([
      #("type", json.string(kind)),
      #("description", json.string(description)),
    ])
  }
  json.object([
    #("type", json.string("object")),
    #(
      "properties",
      json.object([
        #("task", property("string", "The id of a listed prerequisite.")),
        #(
          "offset",
          property("integer", "Where to go on, as the answer before said."),
        ),
      ]),
    ),
    #("additionalProperties", json.bool(False)),
  ])
}

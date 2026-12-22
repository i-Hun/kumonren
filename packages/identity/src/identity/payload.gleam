//// The JSON payload of a turn token, shared by the issue and verify slices.

import gleam/bool
import gleam/dynamic/decode
import gleam/json
import gleam/result
import identity/domain

pub const use_name = "kumoren.turn.v1"

pub type Payload {
  Payload(grant: domain.Grant, expires_at: Int)
}

pub fn encode(payload: Payload) -> String {
  json.object([
    #("use", json.string(use_name)),
    #("turn", json.string(payload.grant.turn_id)),
    #("session", json.string(payload.grant.session_id)),
    #("claim", json.int(payload.grant.claim_number)),
    #("agent", json.string(payload.grant.agent)),
    #("model", json.string(payload.grant.model)),
    #("tools", json.array(payload.grant.tools, json.string)),
    #("exp", json.int(payload.expires_at)),
  ])
  |> json.to_string
}

pub fn decode(text: String) -> Result(Payload, Nil) {
  let decoder = {
    use use_mark <- decode.field("use", decode.string)
    use turn <- decode.field("turn", decode.string)
    use session <- decode.field("session", decode.string)
    use claim <- decode.field("claim", decode.int)
    use agent <- decode.field("agent", decode.string)
    use model <- decode.field("model", decode.string)
    use tools <- decode.field("tools", decode.list(decode.string))
    use expires_at <- decode.field("exp", decode.int)
    decode.success(#(
      use_mark,
      turn,
      session,
      claim,
      agent,
      model,
      tools,
      expires_at,
    ))
  }
  use #(use_mark, turn, session, claim, agent, model, tools, expires_at) <- result.try(
    json.parse(from: text, using: decoder) |> result.replace_error(Nil),
  )
  use <- bool.guard(use_mark != use_name, Error(Nil))
  let grant =
    domain.Grant(
      turn_id: turn,
      session_id: session,
      claim_number: claim,
      agent: agent,
      model: model,
      tools: tools,
    )
  Ok(Payload(grant:, expires_at:))
}

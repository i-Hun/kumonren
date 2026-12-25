//// The claims of a turn token, shared by the issue and verify slices.

import gleam/bool
import gleam/dynamic/decode
import gleam/json
import gleam/option.{None, Some}
import gleam/result
import identity/domain

/// Who issues a turn token, and what it is for. A gateway in front of tools
/// must require both: they keep a turn token apart from any other one.
pub const issuer = "kumonren"

/// What a turn token is for.
pub const audience = "kumonren.turn"

/// `expires_at` is in Unix seconds.
pub type Payload {
  Payload(grant: domain.Grant, expires_at: Int)
}

/// Why the claims of a signed text are no payload of a turn token.
pub type DecodeError {
  NotAPayload(error: json.DecodeError)
  OtherOrigin(issuer: String, audience: String)
}

/// JSON text that is still to be signed.
pub fn encode(payload: Payload) -> String {
  let written_agent = case payload.grant.written_agent {
    Some(agent) -> [#("written_agent", json.string(agent))]
    None -> []
  }
  json.object([
    #("iss", json.string(issuer)),
    #("aud", json.string(audience)),
    #("turn", json.string(payload.grant.turn_id)),
    #("session", json.string(payload.grant.session_id)),
    #("claim", json.int(payload.grant.claim_number)),
    #("agent", json.string(payload.grant.agent)),
    #("model", json.string(payload.grant.model)),
    #("tools", json.array(payload.grant.tools, json.string)),
    #("exp", json.int(payload.expires_at)),
    ..written_agent
  ])
  |> json.to_string
}

/// Checks issuer and audience, not the time and not the fields of the grant.
pub fn decode(text: String) -> Result(Payload, DecodeError) {
  let decoder = {
    use issued_by <- decode.field("iss", decode.string)
    use meant_for <- decode.field("aud", decode.string)
    use turn <- decode.field("turn", decode.string)
    use session <- decode.field("session", decode.string)
    use claim <- decode.field("claim", decode.int)
    use agent <- decode.field("agent", decode.string)
    use model <- decode.field("model", decode.string)
    use tools <- decode.field("tools", decode.list(decode.string))
    // Only the token of an agent that people wrote has it.
    use written_agent <- decode.optional_field(
      "written_agent",
      None,
      decode.map(decode.string, Some),
    )
    use expires_at <- decode.field("exp", decode.int)
    decode.success(#(
      #(issued_by, meant_for),
      turn,
      session,
      claim,
      agent,
      model,
      #(tools, written_agent),
      expires_at,
    ))
  }
  use #(origin, turn, session, claim, agent, model, use_of, expires_at) <- result.try(
    json.parse(from: text, using: decoder) |> result.map_error(NotAPayload),
  )
  let #(issued_by, meant_for) = origin
  use <- bool.guard(
    origin != #(issuer, audience),
    Error(OtherOrigin(issuer: issued_by, audience: meant_for)),
  )
  let grant =
    domain.Grant(
      turn_id: turn,
      session_id: session,
      claim_number: claim,
      agent: agent,
      model: model,
      tools: use_of.0,
      written_agent: use_of.1,
    )
  Ok(Payload(grant:, expires_at:))
}

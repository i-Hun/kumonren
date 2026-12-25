//// The payload codec shared by the two slices.

import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import identity/domain
import identity/payload

fn sample() -> payload.Payload {
  payload.Payload(
    grant: domain.Grant(
      turn_id: "turn-1",
      session_id: "session-1",
      claim_number: 3,
      agent: "agent-1",
      model: "model-1",
      tools: ["atlas.read"],
      written_agent: Some("team/ops/on-call:3"),
    ),
    expires_at: 1065,
  )
}

pub fn payload_survives_json_test() -> Nil {
  let original = sample()
  let text = payload.encode(original)
  let assert Ok(decoded) = payload.decode(text)
  assert decoded.grant == original.grant
  assert decoded.expires_at == original.expires_at
}

pub fn a_token_without_a_written_agent_has_none_test() -> Nil {
  let text =
    payload.encode(sample())
    |> string.replace(",\"written_agent\":\"team/ops/on-call:3\"", "")
  let assert Ok(decoded) = payload.decode(text)
  assert decoded.grant.written_agent == None
}

pub fn another_issuer_or_audience_is_refused_test() -> Nil {
  let text = payload.encode(sample())
  use #(claim, other, refusal) <- list.each([
    #(
      "\"iss\":\"kumonren\"",
      "\"iss\":\"other\"",
      payload.OtherOrigin(issuer: "other", audience: payload.audience),
    ),
    #(
      "\"aud\":\"kumonren.turn\"",
      "\"aud\":\"kumonren.session\"",
      payload.OtherOrigin(issuer: payload.issuer, audience: "kumonren.session"),
    ),
  ])
  let changed = string.replace(text, claim, other)
  assert changed != text
  assert payload.decode(changed) == Error(refusal)
}

pub fn missing_issuer_and_audience_are_refused_test() -> Nil {
  let grant = sample().grant
  let text =
    json.object([
      #("turn", json.string(grant.turn_id)),
      #("session", json.string(grant.session_id)),
      #("claim", json.int(grant.claim_number)),
      #("agent", json.string(grant.agent)),
      #("model", json.string(grant.model)),
      #("tools", json.array(grant.tools, json.string)),
      #("exp", json.int(1065)),
    ])
    |> json.to_string
  let assert Error(payload.NotAPayload(_)) = payload.decode(text)
  Nil
}

pub fn wrong_shape_is_refused_test() -> Nil {
  use text <- list.each([
    "{\"iss\": \"kumonren\", \"aud\": \"kumonren.turn\"}",
    "null",
    "",
  ])
  let assert Error(payload.NotAPayload(_)) = payload.decode(text)
  Nil
}

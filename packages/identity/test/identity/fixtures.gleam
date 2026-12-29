//// Fixed values shared by the tests. No database, no real clock.

import gleam/option.{None}
import identity

pub const secret = "test-secret-with-at-least-thirty-two-bytes"

pub const other_secret = "another-test-secret-with-thirty-two-bytes"

pub fn key() -> identity.SigningKey {
  let assert Ok(key) = identity.signing_key(secret)
  key
}

pub fn other_key() -> identity.SigningKey {
  let assert Ok(key) = identity.signing_key(other_secret)
  key
}

pub fn clock(now: Int) -> identity.Clock {
  identity.clock(now: fn() { now })
}

pub fn grant() -> identity.Grant {
  identity.Grant(
    turn_id: "turn-1",
    session_id: "session-1",
    claim_number: 3,
    agent: "agent-1",
    model: "model-1",
    tools: ["atlas.read"],
    written_agent: None,
  )
}

pub fn issue_at(
  now now: Int,
  grant grant: identity.Grant,
  lifetime_seconds lifetime_seconds: Int,
) -> String {
  let assert Ok(token) =
    identity.issue_turn_token(key(), clock(now), grant:, lifetime_seconds:)
  token
}

pub fn issued() -> String {
  issue_at(now: 1000, grant: grant(), lifetime_seconds: 60)
}

pub fn verify(
  token: String,
  now: Int,
  turn_id: String,
) -> Result(identity.Grant, identity.TokenRefusal) {
  identity.verify_turn_token(key(), clock(now), token:, turn_id:)
}

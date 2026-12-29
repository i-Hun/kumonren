//// The issue slice with a fixed clock and a fixed key.

import gleam/int
import gleam/list
import gleam/option.{Some}
import gleam/string
import identity
import identity/fixtures

fn issue(
  grant: identity.Grant,
  lifetime_seconds: Int,
) -> Result(String, identity.IssueRefusal) {
  identity.issue_turn_token(
    fixtures.key(),
    fixtures.clock(1000),
    grant:,
    lifetime_seconds:,
  )
}

fn invalid_field(result: Result(String, identity.IssueRefusal)) -> String {
  let assert Error(identity.InvalidGrant(field)) = result
  field
}

fn too_long(character: String, limit: Int) -> String {
  string.repeat(character, limit + 1)
}

fn tools(names: List(String)) -> identity.Grant {
  identity.Grant(..fixtures.grant(), tools: names)
}

pub fn valid_grant_is_issued_test() -> Nil {
  let assert Ok(token) = issue(fixtures.grant(), 60)
  assert string.split(token, on: ".") |> list.length == 3
}

pub fn invalid_turn_id_is_named_test() -> Nil {
  let grant = fixtures.grant()
  assert invalid_field(issue(identity.Grant(..grant, turn_id: ""), 60))
    == "turn_id"
  assert invalid_field(issue(identity.Grant(..grant, turn_id: "a b"), 60))
    == "turn_id"
  assert invalid_field(issue(identity.Grant(..grant, turn_id: "ж"), 60))
    == "turn_id"
  assert invalid_field(issue(
      identity.Grant(..grant, turn_id: too_long("a", 64)),
      60,
    ))
    == "turn_id"
  assert invalid_field(issue(identity.Grant(..grant, turn_id: "turn/1"), 60))
    == "turn_id"
}

pub fn invalid_session_id_is_named_test() -> Nil {
  let grant = fixtures.grant()
  assert invalid_field(issue(identity.Grant(..grant, session_id: ""), 60))
    == "session_id"
  assert invalid_field(issue(identity.Grant(..grant, session_id: "a b"), 60))
    == "session_id"
  assert invalid_field(issue(identity.Grant(..grant, session_id: "ж"), 60))
    == "session_id"
  assert invalid_field(issue(
      identity.Grant(..grant, session_id: too_long("a", 64)),
      60,
    ))
    == "session_id"
}

pub fn invalid_claim_number_is_named_test() -> Nil {
  let grant = fixtures.grant()
  assert invalid_field(issue(identity.Grant(..grant, claim_number: 0), 60))
    == "claim_number"
  assert invalid_field(issue(identity.Grant(..grant, claim_number: -1), 60))
    == "claim_number"
}

pub fn invalid_agent_is_named_test() -> Nil {
  let grant = fixtures.grant()
  assert invalid_field(issue(identity.Grant(..grant, agent: ""), 60)) == "agent"
  assert invalid_field(issue(identity.Grant(..grant, agent: "a b"), 60))
    == "agent"
  assert invalid_field(issue(identity.Grant(..grant, agent: "ж"), 60))
    == "agent"
  assert invalid_field(issue(
      identity.Grant(..grant, agent: too_long("a", 128)),
      60,
    ))
    == "agent"
}

pub fn invalid_model_is_named_test() -> Nil {
  let grant = fixtures.grant()
  assert invalid_field(issue(identity.Grant(..grant, model: ""), 60)) == "model"
  assert invalid_field(issue(identity.Grant(..grant, model: "a b"), 60))
    == "model"
  assert invalid_field(issue(identity.Grant(..grant, model: "ж"), 60))
    == "model"
  assert invalid_field(issue(
      identity.Grant(..grant, model: too_long("a", 128)),
      60,
    ))
    == "model"
}

pub fn invalid_tools_are_named_test() -> Nil {
  let many =
    int.range(from: 0, to: 33, with: [], run: list.prepend)
    |> list.map(fn(index) { "tool-" <> int.to_string(index) })
  let duplicate = ["atlas.read", "atlas.read"]
  assert invalid_field(issue(tools([""]), 60)) == "tools"
  assert invalid_field(issue(tools(["a b"]), 60)) == "tools"
  assert invalid_field(issue(tools(["ж"]), 60)) == "tools"
  assert invalid_field(issue(tools([too_long("a", 128)]), 60)) == "tools"
  assert invalid_field(issue(tools(many), 60)) == "tools"
  assert invalid_field(issue(tools(duplicate), 60)) == "tools"
}

pub fn empty_tools_are_allowed_test() -> Nil {
  let assert Ok(_) = issue(tools([]), 60)
  Nil
}

pub fn limits_pass_test() -> Nil {
  let assert Ok(_) =
    issue(
      identity.Grant(
        turn_id: string.repeat("a", 64),
        session_id: string.repeat("b", 64),
        claim_number: 1,
        agent: "agent/1.0:beta",
        model: "model/1.0:beta",
        tools: [
          string.repeat("t", 128),
          "atlas.read",
          "atlas.write",
          "mcp/server:tool",
          "file.name",
        ],
        written_agent: Some("team/ops/on-call:3"),
      ),
      60,
    )
  let assert Ok(_) = issue(tools([]), 60)
  Nil
}

pub fn written_agent_rules_test() -> Nil {
  let written = fn(agent) {
    identity.Grant(..fixtures.grant(), written_agent: Some(agent))
  }
  let assert Ok(_) = issue(written(string.repeat("a", 200)), 60)
  use agent <- list.each(["", "team/ops/on call:3", string.repeat("a", 201)])
  assert invalid_field(issue(written(agent), 60)) == "written_agent"
}

pub fn lifetime_rules_test() -> Nil {
  let grant = fixtures.grant()
  assert issue(grant, 0) == Error(identity.InvalidLifetime)
  assert issue(grant, -1) == Error(identity.InvalidLifetime)
  assert issue(grant, 901) == Error(identity.InvalidLifetime)
  let assert Ok(_) = issue(grant, 1)
  let assert Ok(_) = issue(grant, 900)
  Nil
}

pub fn short_key_is_refused_test() -> Nil {
  assert identity.signing_key("1234567890123456789012345678901")
    == Error(identity.KeyTooShort)
  let assert Ok(_) = identity.signing_key("12345678901234567890123456789012")
  Nil
}

pub fn lifetime_is_checked_before_the_grant_test() -> Nil {
  let grant = identity.Grant(..fixtures.grant(), turn_id: "")
  assert issue(grant, 0) == Error(identity.InvalidLifetime)
}

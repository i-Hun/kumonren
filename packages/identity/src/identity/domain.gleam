//// Rules of a turn token. Pure: no database, clock, network or process.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string

/// Seconds. A token cannot be taken back, so it must not live long.
pub const lifetime_limit = 900

const id_limit = 64

const name_limit = 128

const written_agent_limit = 200

const tool_limit = 32

const id_characters =
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_"

const name_characters =
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.:/"

/// The whole right of one engine for one turn.
pub type Grant {
  Grant(
    turn_id: String,
    session_id: String,
    claim_number: Int,
    agent: String,
    model: String,
    tools: List(String),
    written_agent: Option(String),
  )
}

/// A field that a token may not carry. Its value is not told.
pub type Invalid {
  InvalidField(field: String)
}

/// From one second to `lifetime_limit`.
pub fn valid_lifetime(seconds: Int) -> Bool {
  seconds >= 1 && seconds <= lifetime_limit
}

/// Both slices apply these rules, so a token can never carry a grant that
/// `issue_turn_token` would refuse.
pub fn validate(grant: Grant) -> Result(Grant, Invalid) {
  use <- bool.guard(!is_id(grant.turn_id), Error(InvalidField("turn_id")))
  use <- bool.guard(!is_id(grant.session_id), Error(InvalidField("session_id")))
  use <- bool.guard(grant.claim_number < 1, Error(InvalidField("claim_number")))
  use <- bool.guard(!is_name(grant.agent), Error(InvalidField("agent")))
  use <- bool.guard(!is_name(grant.model), Error(InvalidField("model")))
  use <- bool.guard(
    list.length(grant.tools) > tool_limit,
    Error(InvalidField("tools")),
  )
  use <- bool.guard(
    list.any(grant.tools, fn(tool) { !is_name(tool) }),
    Error(InvalidField("tools")),
  )
  use <- bool.guard(
    list.unique(grant.tools) != grant.tools,
    Error(InvalidField("tools")),
  )
  use <- bool.guard(
    case grant.written_agent {
      Some(agent) -> !is_between(agent, written_agent_limit, name_characters)
      None -> False
    },
    Error(InvalidField("written_agent")),
  )
  Ok(grant)
}

fn is_id(value: String) -> Bool {
  is_between(value, id_limit, id_characters)
}

fn is_name(value: String) -> Bool {
  is_between(value, name_limit, name_characters)
}

fn is_between(value: String, limit: Int, allowed: String) -> Bool {
  let characters = string.to_graphemes(value)
  let length = list.length(characters)
  length > 0
  && length <= limit
  && list.all(characters, string.contains(allowed, _))
}

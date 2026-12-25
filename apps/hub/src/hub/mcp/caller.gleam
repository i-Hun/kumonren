//// Who makes a call through the gateway: the person and the team behind a turn
//// token.

import gleam/bool
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/access
import hub/context.{type Context}
import identity
import mcp_hub.{type CallerRefusal}
import rights
import sessions

const company = "company"

/// The tool of the model that calls a tool of a server.
pub const call_tool = "call_tool"

/// The tool of the model that makes a list of such calls out of a file. The
/// engine reads the file and makes each of them as a `call_tool`.
pub const call_tools = "call_tools"

/// The answers of `sessions` when this engine no longer has the turn.
const over = [
  sessions.ClaimLost,
  sessions.ClaimFinished,
  sessions.NotClaimed,
  sessions.TurnFinished,
  sessions.TurnStopped,
  sessions.UnknownTurn,
]

/// Whose servers and keys a turn uses.
pub type Caller {
  /// `person` asked, also when the agent belongs to a team. `scopes` are those
  /// whose servers the turn may use now.
  Caller(person: String, scopes: List(String))
}

/// `of_grant` for whoever holds the token.
pub fn of_token(
  context: Context,
  token: String,
) -> Result(Caller, CallerRefusal) {
  use grant <- result.try(
    identity.read_turn_token(context.turn_key, context.clock, token:)
    |> result.replace_error(mcp_hub.NotSignedIn),
  )
  of_grant(context, grant)
}

/// The personal agent has the servers of its person, the agent of a team only
/// those of its team and the company. A turn that was not given the tool uses no
/// server.
pub fn of_grant(
  context: Context,
  grant: identity.Grant,
) -> Result(Caller, CallerRefusal) {
  let session_id = grant.session_id
  use _ <- result.try(holds(context, grant))
  use _ <- result.try(
    access.may_work(context, session_id)
    |> result.map_error(fn(obstacle) {
      case obstacle {
        access.NotActive | access.KeyEnded -> mcp_hub.TurnOver
        access.Unknown -> mcp_hub.Undecided
      }
    }),
  )
  use person <- result.try(
    access.owner(context, session_id) |> result.map_error(refused),
  )
  use team <- result.try(
    context.conversations.team(session_id)
    |> result.try_recover(fn(refusal) {
      case refusal == rights.NotFound {
        True -> Ok(None)
        False -> Error(refused(refusal))
      }
    }),
  )
  use scopes <- result.map(
    rights.scopes(rights.postgres(context.db), person:, action: rights.Use)
    |> result.map_error(refused),
  )
  let scopes = case team {
    None -> scopes
    Some(team) ->
      list.filter(scopes, fn(scope) { scope == team || scope == company })
  }
  let scopes = case list.contains(grant.tools, call_tool) {
    True -> scopes
    False -> []
  }
  Caller(person:, scopes:)
}

/// A lease is never shortened, so one second only asks.
fn holds(
  context: Context,
  grant: identity.Grant,
) -> Result(Nil, CallerRefusal) {
  sessions.renew_claim(
    context.turns,
    turn_id: grant.turn_id,
    claim_number: grant.claim_number,
    lease_seconds: 1,
  )
  |> result.map_error(claim_refused)
}

/// Why the turn may not call: it is over, nobody knows now, or a defect.
pub fn claim_refused(refusal: sessions.Refusal) -> CallerRefusal {
  use <- bool.guard(refusal == sessions.TryAgain, mcp_hub.Undecided)
  case list.contains(over, refusal) {
    True -> mcp_hub.TurnOver
    False -> mcp_hub.Broken("sessions: " <> string.inspect(refusal))
  }
}

fn refused(refusal: rights.Refusal) -> CallerRefusal {
  use <- bool.guard(refusal == rights.TryAgain, mcp_hub.Undecided)
  mcp_hub.Broken("rights: " <> string.inspect(refusal))
}

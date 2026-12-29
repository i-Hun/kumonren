//// Who makes a call through the gateway: the person and the team behind a turn
//// token.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/agent_chain
import hub/context.{type Context}
import hub/shared_grant
import hub/turn_access
import identity
import mcp_hub.{type CallerRefusal}
import rights.{type SessionRight}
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
  Caller(person: String, scopes: List(String), tools: Option(List(String)))
}

/// `of_grant` for whoever holds the token.
pub fn of_token(
  context: Context,
  token: String,
) -> Result(Caller, CallerRefusal) {
  use #(_, caller) <- result.map(verified(context, token))
  caller
}

/// The gateway must check again after fetching a key, before spending a yes.
pub fn verified(
  context: Context,
  token: String,
) -> Result(#(identity.Grant, Caller), CallerRefusal) {
  use grant <- result.try(
    identity.read_turn_token(context.turn_key, context.clock, token:)
    |> result.replace_error(mcp_hub.NotSignedIn),
  )
  use caller <- result.map(of_grant(context, grant))
  #(grant, caller)
}

/// The personal agent has the servers of its person, the agent of a team only
/// those of its team and the company. A turn that was not given the tool uses no
/// server.
pub fn of_grant(
  context: Context,
  grant: identity.Grant,
) -> Result(Caller, CallerRefusal) {
  // A shared thread uses no server.
  use <- bool.guard(grant.agent == shared_grant.agent, Error(mcp_hub.TurnOver))
  use _ <- result.try(holds(context, grant))
  use authority <- result.map(
    turn_access.authority(context, grant)
    |> result.map_error(fn(reason) {
      case reason {
        agent_chain.Denied -> mcp_hub.TurnOver
        agent_chain.Unknown -> mcp_hub.Undecided
      }
    }),
  )
  let right = authority.right
  let tools = option.map(authority.agent, fn(agent) { agent.tools })
  Caller(person: right.person, scopes: scopes(right, grant), tools:)
}

/// Which scopes of the caller this turn sees. This does not replace the
/// authority check or the written agent's restriction at the gateway.
pub fn scopes(right: SessionRight, grant: identity.Grant) -> List(String) {
  use <- bool.guard(!list.contains(grant.tools, call_tool), [])
  case right.team {
    None -> right.scopes
    Some(team) ->
      list.filter(right.scopes, fn(scope) { scope == team || scope == company })
  }
}

/// The same restriction applies to discovery, saved answers and dispatch.
pub fn catalog(who: Caller, store: mcp_hub.Catalog) -> mcp_hub.Catalog {
  case who.tools {
    None -> store
    Some(tools) -> mcp_hub.only(store, tools)
  }
}

/// Do not reuse scopes or the owner of a key after waiting for a provider.
pub fn recheck(
  context: Context,
  token: String,
  who: Caller,
) -> Result(Nil, CallerRefusal) {
  use current <- result.try(of_token(context, token))
  use <- bool.guard(who != current, Error(mcp_hub.TurnOver))
  Ok(Nil)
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

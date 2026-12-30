//// Which written agent a message may name for its conversation.

import api_keys
import gleam/bool
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/access
import hub/context.{type Context}
import hub/key_session
import hub/reply
import hub/skills.{type Address, Address}
import hub/written_agent.{type Stop, NotThere, Unknown}
import pog
import sessions
import skill_hub
import wisp.{type Response}

pub type Keep =
  fn(pog.Connection, Bool) -> Result(Nil, sessions.Refusal)

/// Checks the agent that a message names, as `scope/name`. `next` gets what
/// writes it down for the conversation, or nothing when there is nothing to
/// write.
pub fn choose(
  context: Context,
  session_id: String,
  wanted: Option(String),
  next: fn(Option(Keep)) -> Response,
) -> Response {
  let choice = case wanted {
    None -> Ok(Same)
    Some(agent) -> named(context, session_id, agent)
  }
  case choice {
    Ok(New(agent)) ->
      next(Some(fn(tx, first) { keep(tx, session_id, agent, first) }))
    Ok(Same) -> next(None)
    Ok(Other) -> reply.problem("other_agent", 409)
    Error(NotThere) -> reply.problem("unknown_agent", 404)
    Error(Unknown) -> reply.problem("try_again", 503)
  }
}

type Choice {
  /// The conversation had no choice yet.
  New(agent: Address)
  Same
  Other
}

/// A key fixes the choice, not the right to keep using it.
fn named(
  context: Context,
  session_id: String,
  wanted: String,
) -> Result(Choice, Stop) {
  use wanted <- result.try(written_agent.address(context, wanted))
  use key <- result.try(
    api_keys.payer(context.database, session_id:)
    |> result.map_error(fn(trouble) {
      key_session.log(trouble)
      Unknown
    }),
  )
  use chosen <- result.try(written_agent.chosen(context, session_id))
  case chosen, key {
    Some(#(agent, _)), _ if agent == wanted ->
      in_use(context, session_id, wanted) |> result.replace(Same)
    Some(_), _ | None, Some(_) -> Ok(Other)
    None, None -> {
      use Nil <- result.try(in_use(context, session_id, wanted))
      written_agent.in_service(context.database, wanted)
      |> result.replace(New(wanted))
    }
  }
}

fn keep(
  transaction: pog.Connection,
  session_id: String,
  agent: Address,
  first: Bool,
) -> Result(Nil, sessions.Refusal) {
  use <- bool.guard(
    written_agent.is_personal(agent) && !first,
    Error(sessions.OtherAgent),
  )
  let Address(scope:, name:) = agent
  case
    skill_hub.choose_agent(transaction, conversation: session_id, scope:, name:)
    |> result.map_error(written_agent.refused)
  {
    Ok(True) -> Ok(Nil)
    // Another message was faster. The next try hears which agent it chose.
    Ok(False) | Error(NotThere) | Error(Unknown) -> Error(sessions.TryAgain)
  }
}

/// The person of the conversation may use the version in use.
fn in_use(
  context: Context,
  session_id: String,
  agent: Address,
) -> Result(Nil, Stop) {
  use right <- result.try(
    access.right_of(context, session_id) |> result.replace_error(Unknown),
  )
  written_agent.published(context, right.person, right.team, agent)
  |> result.replace(Nil)
}

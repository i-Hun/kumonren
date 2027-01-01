//// Whose settings decide whether a call of a conversation waits. A
//// person only adds questions to what the installation asks: what their
//// settings cannot change is what the level asks about.

import api_keys
import audit
import autonomy_ceiling
import autonomy_store
import gleam/dict
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/autonomy
import hub/autonomy_api
import hub/ceiling
import hub/claimed_meter
import hub/context.{type Context}
import hub/conversation_rule
import hub/key_session
import hub/paying_session
import hub/reply
import hub/team_board/shared
import mcp_calls
import mcp_hub
import person_autonomy.{
  type Aspect, AgentDecides, AskMe, Final, Limited, Send, Skill, Undo,
}
import pog
import rights
import storage
import task_stuck
import task_threads
import tasks
import wisp.{type Response}

/// The card of the personal board that a conversation works on.
pub type Card {
  Card(board: String, task: String)
}

pub type Governed {
  /// A team, or a conversation that a key pays for: the level, and for a team
  /// also its question before a critical action.
  ByLevel(asks_critical: Bool)
  ByPerson(resolved: person_autonomy.Resolved, card: Option(Card))
}

/// The settings could not be read now.
pub type Unread {
  Unread
}

/// Goes on for a request of a turn with whose settings decide.
pub fn governed(
  context: Context,
  session_id: String,
  next: fn(Governed) -> Response,
) -> Response {
  case of(context, session_id) {
    Ok(found) -> next(found)
    Error(Unread) -> reply.problem("try_again", 503)
  }
}

/// An executor counts as the conversation of its lead. A run of a card follows
/// the mode of the conversation that created the card.
pub fn of(context: Context, session_id: String) -> Result(Governed, Unread) {
  of_with_right(context, session_id, context.conversations.right)
}

/// Reads skill policy on the supplied connection, including in a writer.
pub fn for_skill(context: Context, session_id: String) -> Result(Bool, Unread) {
  let live = rights.in_transaction(context.database)
  let read = claimed_meter.session_right(live, _)
  use governed <- result.map(of_with_right(context, session_id, read))
  asks_about(governed, Skill)
}

fn of_with_right(
  context: Context,
  session_id: String,
  read_right: fn(String) -> Result(rights.SessionRight, rights.Refusal),
) -> Result(Governed, Unread) {
  use root <- paying_personal(context.database, session_id)
  use right <- result.try(read_right(root) |> result.replace_error(Unread))
  case right.team {
    Some(team) -> of_team(context.database, team)
    None -> of_personal(context, context.database, right.person, root)
  }
}

/// The agent of a team asks before a critical action unless a lead turned that
/// off. `team` is the scope `team/NAME`.
pub fn of_team(db: pog.Connection, team: String) -> Result(Governed, Unread) {
  autonomy_ceiling.team_asks(db, team)
  |> result.map(ByLevel)
  |> result.replace_error(Unread)
}

/// A conversation paid for by a key is governed only by the installation.
pub fn paying_personal(
  db: pog.Connection,
  session_id: String,
  next: fn(String) -> Result(Governed, Unread),
) -> Result(Governed, Unread) {
  use root <- result.try(
    paying_session.of(db, session_id) |> result.replace_error(Unread),
  )
  case api_keys.payer(db, session_id: root) {
    Ok(Some(_)) -> Ok(ByLevel(False))
    Ok(None) -> next(root)
    Error(trouble) -> {
      key_session.log(trouble)
      Error(Unread)
    }
  }
}

fn board_of(context: Context, person: String) -> String {
  shared.id(shared.personal(context, person, audit.Engine))
}

/// A personal conversation of `person` that no key pays for.
pub fn of_personal(
  context: Context,
  db: pog.Connection,
  person: String,
  session_id: String,
) -> Result(Governed, Unread) {
  let board = board_of(context, person)
  use task <- result.try(
    task_threads.task_of(db, board, session_id)
    |> result.replace_error(Unread),
  )
  use chain <- result.try(
    conversation_rule.chain(db, board, session_id)
    |> result.replace_error(Unread),
  )
  use held <- result.try(
    conversation_rule.holding(db, chain) |> result.replace_error(Unread),
  )
  let chosen = option.map(held, fn(one) { one.mode })
  use context <- result.try(
    ceiling.of_chain(context, db, board, chain) |> result.replace_error(Unread),
  )
  use resolved <- result.map(resolve(context, db, person, chosen))
  ByPerson(resolved, option.map(task, Card(board, _)))
}

/// Whether the person wants to be asked about `aspect` here. Where only the
/// level holds, the person is asked as without their settings.
pub fn asks_about(governed: Governed, aspect: Aspect) -> Bool {
  case governed {
    ByLevel(..) -> False
    ByPerson(resolved:, ..) -> person_autonomy.value(resolved, aspect) == AskMe
  }
}

/// Whether the agent decides `aspect` because the person lets it.
pub fn leaves(governed: Governed, aspect: Aspect) -> Bool {
  case governed {
    ByLevel(..) -> False
    ByPerson(resolved:, ..) ->
      person_autonomy.value(resolved, aspect) == AgentDecides
  }
}

/// Puts what the agent decided into the history of the card of this run.
pub fn decided(
  context: Context,
  governed: Governed,
  aspect: Aspect,
) -> Result(Nil, Unread) {
  use tx <- storage.transaction(context.database, fn(_) { Unread })
  decided_in(tx, governed, aspect)
}

/// Puts the decision in the history within the transaction that carries it out.
pub fn decided_in(
  transaction: pog.Connection,
  governed: Governed,
  aspect: Aspect,
) -> Result(Nil, Unread) {
  note(governed, Some(aspect))(transaction) |> result.replace_error(Unread)
}

/// The settings of the person at the level of this context.
pub fn resolve(
  context: Context,
  db: pog.Connection,
  person: String,
  mode: Option(person_autonomy.ConversationMode),
) -> Result(person_autonomy.Resolved, Unread) {
  use settings <- result.map(
    autonomy_store.settings(db, person:) |> result.replace_error(Unread),
  )
  person_autonomy.resolve(autonomy_api.level(context), settings, mode)
}

/// Whether the person lets the agent of this conversation of their board
/// decide `aspect`. Where only the level holds, it is as in Limited mode.
pub fn lets(
  context: Context,
  db: pog.Connection,
  person: String,
  session_id: String,
  aspect: Aspect,
) -> Result(Bool, Unread) {
  use governed <- result.map(of_session(context, db, person, session_id))
  case governed {
    ByLevel(..) -> person_autonomy.mode_value(Limited, aspect) == AgentDecides
    ByPerson(resolved:, ..) ->
      person_autonomy.value(resolved, aspect) == AgentDecides
  }
}

/// A conversation of the personal board of `person`.
pub fn of_session(
  context: Context,
  db: pog.Connection,
  person: String,
  session_id: String,
) -> Result(Governed, Unread) {
  case api_keys.payer(db, session_id:) {
    Ok(Some(_)) -> Ok(ByLevel(False))
    Ok(None) -> of_personal(context, db, person, session_id)
    Error(trouble) -> {
      key_session.log(trouble)
      Error(Unread)
    }
  }
}

/// Whether the person wants to be asked about a tool that the catalog marks so.
pub fn wants(governed: Governed, tool: String, mark: mcp_hub.Mode) -> Bool {
  asks(governed, tool, aspect(mark))
}

/// Whether the person wants to be asked about a call of `tool` that changes
/// this. Only a rule of the tool makes them asked about one that reads.
pub fn asks(governed: Governed, tool: String, changes: Option(Aspect)) -> Bool {
  case governed {
    ByLevel(asks_critical:) -> asks_critical && changes == Some(Final)
    ByPerson(resolved:, ..) ->
      case changes {
        None -> dict.get(resolved.tools, tool) == Ok(AskMe)
        Some(aspect) ->
          person_autonomy.tool_value(resolved, tool, aspect) == AskMe
      }
  }
}

/// What a call of a tool with this mark changes.
pub fn aspect(mark: mcp_hub.Mode) -> Option(Aspect) {
  case mark == mcp_hub.ask_alone, mark == mcp_hub.ask {
    True, _ -> Some(Final)
    False, True -> Some(Undo)
    False, False -> None
  }
}

/// `store` with the questions of the person.
pub fn catalog(
  context: Context,
  governed: Governed,
  store: mcp_hub.Catalog,
) -> mcp_hub.Catalog {
  case governed {
    ByLevel(asks_critical: False) -> store
    ByLevel(asks_critical: True) | ByPerson(..) ->
      autonomy.personal(
        store,
        context.autonomy,
        fn() { autonomy.rules_of(context.database) },
        fn(tool, mark) { wants(governed, tool, mark) },
      )
  }
}

/// What a call of `tool` needs, when the installation alone says `mode`.
pub fn mode(
  context: Context,
  governed: Governed,
  scopes: List(String),
  tool: String,
  mode: mcp_hub.Mode,
) -> Result(mcp_hub.Mode, mcp_hub.CatalogRefusal) {
  case governed {
    // The level of a team or a card, or the person, may ask all the same.
    ByPerson(..) | ByLevel(..) if mode == mcp_hub.allow -> {
      let store = case governed {
        ByLevel(asks_critical: False) ->
          autonomy.catalog(context.database, context.autonomy)
        ByLevel(asks_critical: True) | ByPerson(..) ->
          catalog(context, governed, mcp_hub.catalog(context.database))
      }
      mcp_hub.describe_tool(store, scopes:, reference: tool)
      |> result.map(fn(about) { about.mode })
    }
    ByPerson(..) | ByLevel(..) -> Ok(mode)
  }
}

/// Whether the person wants to be asked about a message in their name.
pub fn asks_send(governed: Governed) -> Bool {
  asks(governed, "send", Some(Send))
}

/// What to write with a message that goes without a question.
pub fn sending(
  governed: Governed,
) -> fn(pog.Connection) -> Result(Nil, mcp_calls.Refusal) {
  note(governed, Some(Send))
}

/// The same for a call of a tool of a server. Read before the transaction.
pub fn noting(
  context: Context,
  governed: Governed,
  scopes: List(String),
  tool: String,
  failed: fn(mcp_hub.CatalogRefusal) -> answer,
  next: fn(fn(pog.Connection) -> Result(Nil, mcp_calls.Refusal)) -> answer,
) -> answer {
  case governed {
    ByPerson(card: Some(_), ..) -> {
      let store = mcp_hub.catalog(context.database)
      case mcp_hub.describe_tool(store, scopes:, reference: tool) {
        Ok(about) -> next(note(governed, aspect(about.mode)))
        Error(refusal) -> failed(refusal)
      }
    }
    ByPerson(card: None, ..) | ByLevel(..) -> next(note(governed, None))
  }
}

/// The history of a card shows what the agent decided where Limited mode asks.
fn note(
  governed: Governed,
  aspect: Option(Aspect),
) -> fn(pog.Connection) -> Result(Nil, mcp_calls.Refusal) {
  fn(tx) {
    case governed, aspect {
      ByPerson(card: Some(card), ..), Some(aspect) ->
        case person_autonomy.mode_value(Limited, aspect) == AskMe {
          True ->
            task_stuck.noted(
              tx,
              card.board,
              card.task,
              person_autonomy.aspect_id(aspect),
            )
            |> result.map_error(unwritten)
          False -> Ok(Nil)
        }
      ByPerson(..), _ | ByLevel(..), _ -> Ok(Nil)
    }
  }
}

fn unwritten(refusal: tasks.Refusal) -> mcp_calls.Refusal {
  case refusal {
    tasks.Failed(detail) -> mcp_calls.Broken(detail)
    tasks.TryAgain
    | tasks.Invalid(_)
    | tasks.IdReused
    | tasks.Cycle
    | tasks.NotAllowed
    | tasks.StaleClaim
    | tasks.UnknownTask
    | tasks.ClaimKeyReused -> mcp_calls.TryAgain
  }
}

//// Whose settings decide whether a call of a conversation waits. A
//// person only adds questions to what the installation asks: what their
//// settings cannot change is what the level asks about.

import api_keys
import audit
import autonomy_ceiling
import autonomy_store
import gleam/bool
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
  type Aspect, AgentDecides, AskMe, Final, Limited, Send, Skill, Undo, Yolo,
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
  /// A team: the level and, unless turned off, its extra critical question.
  ByLevel(asks_critical: Bool)
  ByPerson(resolved: person_autonomy.Resolved, card: Option(Card))
  /// A conversation that a key of the person pays for. A program never decides
  /// more by itself than in Limited mode.
  ByProgram(resolved: person_autonomy.Resolved)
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
  use root <- result.try(
    paying_session.of(context.database, session_id)
    |> result.replace_error(Unread),
  )
  use right <- result.try(read_right(root) |> result.replace_error(Unread))
  of_right(context, context.database, right, root)
}

/// Of the conversation that counts for a turn, with the right to it.
pub fn of_right(
  context: Context,
  db: pog.Connection,
  right: rights.SessionRight,
  root: String,
) -> Result(Governed, Unread) {
  case right.team {
    None -> of_session(context, db, right.person, root)
    Some(team) -> {
      use program <- result.try(paid_by_key(db, root))
      use <- bool.guard(program, Ok(ByLevel(False)))
      autonomy_ceiling.team_asks(db, team)
      |> result.map(ByLevel)
      |> result.replace_error(Unread)
    }
  }
}

fn paid_by_key(db: pog.Connection, session_id: String) -> Result(Bool, Unread) {
  api_keys.payer(db, session_id:)
  |> result.map(option.is_some)
  |> result.map_error(fn(trouble) {
    key_session.log(trouble)
    Unread
  })
}

fn board_of(context: Context, person: String) -> String {
  shared.id(shared.personal(context, person, audit.Engine))
}

/// A conversation of the personal board of `person`.
pub fn of_session(
  context: Context,
  db: pog.Connection,
  person: String,
  session_id: String,
) -> Result(Governed, Unread) {
  use program <- result.try(paid_by_key(db, session_id))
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
  use settings <- result.map(
    autonomy_store.settings(db, person:) |> result.replace_error(Unread),
  )
  let level = autonomy_api.level(context)
  case of_settings(level, settings, chosen, program:) {
    ByPerson(resolved:, ..) ->
      ByPerson(resolved, option.map(task, Card(board, _)))
    ByProgram(..) as governed | ByLevel(..) as governed -> governed
  }
}

/// What the settings of a person say in a conversation with this mode, for the
/// person or for a `program` with their key.
pub fn of_settings(
  level: person_autonomy.Level,
  settings: person_autonomy.Settings,
  mode: Option(person_autonomy.ConversationMode),
  program program: Bool,
) -> Governed {
  use <- bool.guard(
    !program,
    ByPerson(person_autonomy.resolve(level, settings, mode), None),
  )
  // Nobody watches a program, so what only the default mode asks about goes
  // on. What the person chose still waits for them.
  let settings = case settings.mode == person_autonomy.default_mode {
    True -> person_autonomy.Settings(..settings, mode: Yolo)
    False -> settings
  }
  ByProgram(person_autonomy.resolve(level, settings, mode))
}

/// Whether the person wants to be asked about `aspect` here. Where only the
/// level holds, the person is asked as without their settings.
pub fn asks_about(governed: Governed, aspect: Aspect) -> Bool {
  case governed {
    ByLevel(..) -> False
    ByPerson(resolved:, ..) | ByProgram(resolved:) ->
      person_autonomy.value(resolved, aspect) == AskMe
  }
}

/// Whether the agent decides `aspect` because the person lets it.
pub fn leaves(governed: Governed, aspect: Aspect) -> Bool {
  case governed {
    ByLevel(..) | ByProgram(..) -> False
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
/// decide `aspect`.
pub fn lets(
  context: Context,
  db: pog.Connection,
  person: String,
  session_id: String,
  aspect: Aspect,
) -> Result(Bool, Unread) {
  use governed <- result.map(of_session(context, db, person, session_id))
  decides(governed, aspect)
}

/// Whether the agent decides `aspect`. Where a program works, and where only
/// the level holds, it decides no more than in Limited mode.
pub fn decides(governed: Governed, aspect: Aspect) -> Bool {
  let in_limited = person_autonomy.mode_value(Limited, aspect) == AgentDecides
  case governed {
    ByLevel(..) -> in_limited
    ByProgram(..) -> in_limited && !asks_about(governed, aspect)
    ByPerson(resolved:, ..) ->
      person_autonomy.value(resolved, aspect) == AgentDecides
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
    ByPerson(resolved:, ..) | ByProgram(resolved:) ->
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
    ByLevel(asks_critical: True) | ByPerson(..) | ByProgram(..) ->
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
  use <- bool.guard(mode != mcp_hub.allow, Ok(mode))
  // The level of a team or a card, or the person, may ask all the same.
  let store = case governed {
    ByLevel(asks_critical: False) ->
      autonomy.catalog(context.database, context.autonomy)
    ByLevel(asks_critical: True) | ByPerson(..) | ByProgram(..) ->
      catalog(context, governed, mcp_hub.catalog(context.database))
  }
  mcp_hub.describe_tool(store, scopes:, reference: tool)
  |> result.map(fn(about) { about.mode })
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
    ByPerson(card: None, ..) | ByProgram(..) | ByLevel(..) ->
      next(note(governed, None))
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
      ByPerson(..), _ | ByProgram(..), _ | ByLevel(..), _ -> Ok(Nil)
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

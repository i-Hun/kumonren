//// The level of autonomy that holds for one conversation, card or board: the
//// strictest of the installation, the team and the cards that the conversation
//// works for. It is read when it is needed, so a changed limit
//// holds for the next call of work that is queued or running.

import autonomy_ceiling.{type Limits}
import delegation
import gleam/bool
import gleam/dict
import gleam/list
import gleam/option
import gleam/result
import gleam/set
import hub/autonomy
import hub/claimed_meter
import hub/context.{type Context, Context, McpTools}
import hub/conversation_rule
import hub/paying_session
import hub/reply
import person_autonomy.{type Level}
import pog
import rights
import storage
import task_stuck
import task_threads
import wisp.{type Response}

/// The limits could not be read now.
pub type Unread {
  Unread
}

/// Goes on for a call of a turn at the level of its conversation.
pub fn within(
  context: Context,
  session_id: String,
  next: fn(Context) -> Response,
) -> Response {
  case of_session(context, context.database, session_id) {
    Ok(context) -> next(context)
    Error(Unread) -> reply.problem("try_again", 503)
  }
}

/// Goes on for a request about new cards at the level of their team.
pub fn on_team(
  context: Context,
  team: String,
  next: fn(Context) -> Response,
) -> Response {
  case autonomy_ceiling.of_board(context.database, "team/" <> team) {
    Ok(limits) -> next(narrowed(context, limits.board))
    Error(storage.Unavailable) -> reply.problem("try_again", 503)
    Error(storage.Constraint(detail)) | Error(storage.Defect(detail)) ->
      reply.defect("autonomy limit: " <> detail)
  }
}

/// An executor counts as the conversation of its lead, and the run of a card as
/// the conversations that led to it: a card made under a limit keeps it.
pub fn of_session(
  context: Context,
  db: pog.Connection,
  session_id: String,
) -> Result(Context, Unread) {
  use board <- result.try(board_of(db, session_id))
  of_chain(context, db, board, [session_id])
}

/// As `of_session`, and no limit of the board changes before the transaction
/// ends.
pub fn held(
  context: Context,
  transaction: pog.Connection,
  session_id: String,
) -> Result(Context, Unread) {
  use board <- result.try(board_of(transaction, session_id))
  use Nil <- result.try(
    autonomy_ceiling.hold(transaction, board) |> result.replace_error(Unread),
  )
  of_session(context, transaction, session_id)
}

/// `of_session` for a chain of conversations that the caller has read.
pub fn of_chain(
  context: Context,
  db: pog.Connection,
  board: String,
  chain: List(String),
) -> Result(Context, Unread) {
  use limits <- limited(context, db, board)
  use found <- result.try(leads(db, chain))
  let sessions = list.append(chain, list.flat_map(chain, led(found, _)))
  use above <- result.map(behind(db, board, sessions))
  narrowed(context, autonomy_ceiling.on(limits, above(sessions)))
}

/// For work on all of these cards of the board, whoever does it.
pub fn of_cards(
  context: Context,
  db: pog.Connection,
  board: String,
  tasks: List(String),
) -> Result(Context, Unread) {
  use limits <- limited(context, db, board)
  use level <- result.map(levels(db, board, limits, tasks))
  narrowed(
    context,
    list.fold(tasks, limits.board, fn(strictest, task) {
      person_autonomy.strictest(strictest, level(task))
    }),
  )
}

/// The limit that holds for each of these cards: of the board, of the card and
/// of the cards whose runs led to it. The level of the installation is not in
/// it.
pub fn of_results(
  db: pog.Connection,
  board: String,
  tasks: List(String),
) -> Result(fn(String) -> Level, Unread) {
  use limits <- result.try(
    autonomy_ceiling.of_board(db, board) |> result.replace_error(Unread),
  )
  levels(db, board, limits, tasks)
}

fn levels(
  db: pog.Connection,
  board: String,
  limits: Limits,
  tasks: List(String),
) -> Result(fn(String) -> Level, Unread) {
  use <- bool.guard(
    dict.is_empty(limits.tasks) || tasks == [],
    Ok(fn(_) { limits.board }),
  )
  use origins <- result.try(
    task_stuck.origins(db, board, tasks) |> result.replace_error(Unread),
  )
  use found <- result.try(leads(db, tasks))
  // A card comes from a conversation or is a part that one split off.
  let sessions = fn(task) {
    case dict.get(origins, task) {
      Ok(origin) -> [origin, ..led(found, task)]
      Error(Nil) -> led(found, task)
    }
  }
  use above <- result.map(behind(db, board, list.flat_map(tasks, sessions)))
  fn(task) { autonomy_ceiling.on(limits, [task, ..above(sessions(task))]) }
}

type Leads =
  dict.Dict(String, List(String))

fn leads(db: pog.Connection, parts: List(String)) -> Result(Leads, Unread) {
  delegation.leads(db, parts) |> result.replace_error(Unread)
}

fn led(found: Leads, part: String) -> List(String) {
  dict.get(found, part) |> result.unwrap([])
}

/// The cards behind these conversations: what `cards_above` finds, and behind
/// each card that is a part the conversations that led to it, and so on. A part
/// that is run again works in a conversation that nobody split off.
fn behind(
  db: pog.Connection,
  board: String,
  sessions: List(String),
) -> Result(fn(List(String)) -> List(String), Unread) {
  use steps <- result.map(explored(db, board, sessions, dict.new()))
  fn(from) { reached(steps, from, set.new()) }
}

/// For each conversation: the cards above it, each with the conversations that
/// led to that card as a part.
type Steps =
  dict.Dict(String, List(#(String, List(String))))

fn explored(
  db: pog.Connection,
  board: String,
  sessions: List(String),
  steps: Steps,
) -> Result(Steps, Unread) {
  let fresh =
    list.unique(sessions) |> list.filter(fn(s) { !dict.has_key(steps, s) })
  use <- bool.guard(fresh == [], Ok(steps))
  use cards <- result.try(cards_above(db, board, fresh))
  let all = list.unique(list.flat_map(fresh, cards))
  use found <- result.try(leads(db, all))
  let steps =
    list.fold(fresh, steps, fn(steps, session) {
      let above =
        list.map(cards(session), fn(card) { #(card, led(found, card)) })
      dict.insert(steps, session, above)
    })
  explored(db, board, list.flat_map(all, led(found, _)), steps)
}

fn reached(
  steps: Steps,
  sessions: List(String),
  seen: set.Set(String),
) -> List(String) {
  case sessions {
    [] -> []
    [session, ..rest] -> {
      use <- bool.lazy_guard(set.contains(seen, session), fn() {
        reached(steps, rest, seen)
      })
      let above = dict.get(steps, session) |> result.unwrap([])
      let next = list.flat_map(above, fn(step) { step.1 })
      list.append(
        list.map(above, fn(step) { step.0 }),
        reached(steps, list.append(next, rest), set.insert(seen, session)),
      )
    }
  }
}

/// The cards that led to each of these conversations: the one it works on, the
/// one whose run made that card, and so on.
fn cards_above(
  db: pog.Connection,
  board: String,
  sessions: List(String),
) -> Result(fn(String) -> List(String), Unread) {
  use chains <- result.try(
    conversation_rule.chains(db, board, list.unique(sessions))
    |> result.replace_error(Unread),
  )
  use cards <- result.map(
    dict.values(chains)
    |> list.flatten
    |> list.unique
    |> list.try_map(fn(session) {
      use task <- result.map(
        task_threads.task_of(db, board, session) |> result.replace_error(Unread),
      )
      #(session, option.map(task, list.wrap) |> option.unwrap([]))
    })
    |> result.map(dict.from_list),
  )
  fn(session) {
    dict.get(chains, session)
    |> result.unwrap([])
    |> list.flat_map(led(cards, _))
  }
}

/// The board that counts for the conversation.
fn board_of(db: pog.Connection, session_id: String) -> Result(String, Unread) {
  use root <- result.try(
    paying_session.of(db, session_id) |> result.replace_error(Unread),
  )
  use right <- result.map(
    claimed_meter.session_right(rights.in_transaction(db), root)
    |> result.replace_error(Unread),
  )
  option.unwrap(right.team, "person/" <> right.person)
}

fn limited(
  context: Context,
  db: pog.Connection,
  board: String,
  next: fn(Limits) -> Result(Context, Unread),
) -> Result(Context, Unread) {
  use limits <- result.try(
    autonomy_ceiling.of_board(db, board) |> result.replace_error(Unread),
  )
  use <- bool.guard(autonomy_ceiling.none(limits), Ok(context))
  next(limits)
}

/// Never wider than before.
fn narrowed(context: Context, level: Level) -> Context {
  let installation = autonomy.ceiling(context.autonomy)
  let strictest = person_autonomy.strictest(installation, level)
  use <- bool.guard(strictest == installation, context)
  let level = autonomy.of_ceiling(strictest)
  let catalog = autonomy.catalog(context.database, level)
  Context(
    ..context,
    autonomy: level,
    mcp: option.map(context.mcp, fn(mcp) { McpTools(..mcp, catalog:) }),
  )
}

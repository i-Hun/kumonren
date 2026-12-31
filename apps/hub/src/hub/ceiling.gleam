//// The level of autonomy that holds for one conversation, card or board: the
//// strictest of the installation, the team and the cards that the conversation
//// works for. It is read when it is needed, so a changed limit
//// holds for the next call of work that is queued or running.

import autonomy_ceiling.{type Limits}
import gleam/bool
import gleam/list
import gleam/option
import gleam/result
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
  use #(board, root) <- result.try(place(db, session_id))
  use limits <- limited(context, db, board)
  use chain <- result.try(
    conversation_rule.chain(db, board, root) |> result.replace_error(Unread),
  )
  along(context, db, board, limits, chain)
}

/// As `of_session`, and no limit of the board changes before the transaction
/// ends.
pub fn held(
  context: Context,
  transaction: pog.Connection,
  session_id: String,
) -> Result(Context, Unread) {
  use #(board, _) <- result.try(place(transaction, session_id))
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
  along(context, db, board, limits, chain)
}

/// For work on all of these cards of the board, whoever does it.
pub fn of_cards(
  context: Context,
  db: pog.Connection,
  board: String,
  tasks: List(String),
) -> Result(Context, Unread) {
  use limits <- limited(context, db, board)
  Ok(narrowed(context, autonomy_ceiling.on(limits, tasks)))
}

/// The board of the conversation and the one that counts for it.
fn place(
  db: pog.Connection,
  session_id: String,
) -> Result(#(String, String), Unread) {
  use root <- result.try(
    paying_session.of(db, session_id) |> result.replace_error(Unread),
  )
  use right <- result.map(
    claimed_meter.session_right(rights.in_transaction(db), root)
    |> result.replace_error(Unread),
  )
  #(option.unwrap(right.team, "person/" <> right.person), root)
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

fn along(
  context: Context,
  db: pog.Connection,
  board: String,
  limits: Limits,
  chain: List(String),
) -> Result(Context, Unread) {
  use tasks <- result.map(
    list.try_map(chain, task_threads.task_of(db, board, _))
    |> result.replace_error(Unread),
  )
  narrowed(context, autonomy_ceiling.on(limits, option.values(tasks)))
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

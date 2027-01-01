//// Conversation lists, titles, removal, and what their person has seen.
//// The caller knows whose the sessions are: this checks no right.

import gleam/dict.{type Dict}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import sessions/activity/postgres
import sessions/conversation_list/postgres as conversation_list
import sessions/conversation_list/title as conversation_title
import storage

/// One conversation in a list.
pub type Listed =
  conversation_list.Entry

/// The position after a page, checked when it comes from outside.
pub const position = conversation_list.position

/// The newest of these sessions after a position, at most so many.
pub const page_of = conversation_list.page_of

/// The same of every session but these.
pub const page_except = conversation_list.page_except

/// The newest of these sessions with a running turn, at most so many.
pub const running_of = conversation_list.running_of

/// The same of every session but these.
pub const running_except = conversation_list.running_except

/// One line of 1 to 200 characters, trimmed.
pub const title = conversation_title.new

pub const title_text = conversation_title.text

/// Returns `False` if there is no such session. Joins the caller's transaction.
pub const rename = conversation_list.rename

/// Calls a conversation by the first line of a text. Joins the caller's
/// transaction.
pub fn name_by(
  transaction: pog.Connection,
  session_id: String,
  text: String,
) -> Result(Nil, storage.Failure) {
  case title(conversation_title.of_message(text)) {
    None -> Ok(Nil)
    Some(title) -> rename(transaction, session_id, title) |> result.replace(Nil)
  }
}

/// Only hides: text stays and running turns go on. A new message brings the
/// conversation back. Returns `False` if there is no such session.
pub const remove = conversation_list.remove

/// What a turn is now. `Waiting` has a deadline ahead and no engine works on
/// it.
pub type Phase {
  Running
  Waiting
  Stopping
  Stopped
  Done
  Failed
}

pub type Turn {
  Turn(turn_id: String, phase: Phase)
}

pub type Activity {
  Activity(
    session_id: String,
    /// Every turn, oldest first.
    turn_ids: List(String),
    /// The running turn, or the one of the latest message if none runs.
    turn: Turn,
    /// The news that the person has seen last.
    seen_mark: Option(String),
  )
}

/// One query for all of them. A session without a turn is not in the answer.
pub fn read(
  database: pog.Connection,
  session_ids: List(String),
) -> Result(List(Activity), storage.Failure) {
  use found <- result.map(postgres.read(database, session_ids))
  list.map(found, fn(session) {
    Activity(
      session_id: session.session_id,
      turn_ids: session.turn_ids,
      turn: Turn(session.turn_id, phase(session.phase)),
      seen_mark: session.seen_mark,
    )
  })
}

/// What each of these turns is now, in one query without their texts. A turn
/// that does not exist is not in the answer.
pub fn phases(
  database: pog.Connection,
  turn_ids: List(String),
) -> Result(Dict(String, Phase), storage.Failure) {
  use found <- result.map(postgres.phases(database, turn_ids))
  dict.from_list(found) |> dict.map_values(fn(_, found) { phase(found) })
}

/// The seconds that each turn has taken, until now for an open one.
pub const turn_seconds = postgres.turn_seconds

/// No automated opening or correction, read or not. An unread correction can
/// move to a later turn when the first one stops.
pub const interactive = postgres.interactive

/// Whether a person wrote the opening or a correction of the turn.
pub const person_present = postgres.person_present

/// The session and sequence of every automated correction of the turn, read or
/// not. The opening is not a correction.
pub const corrections = postgres.corrections

/// A message of one turn: the one that opened it, or one that it took in.
pub type TurnMessage =
  postgres.TurnMessage

/// The messages of the turn that this message opened or that took it in, in the
/// order sent. None while no turn has it.
pub const turn_messages = postgres.turn_messages

/// A message that a person typed.
pub type PersonMessage =
  postgres.PersonMessage

/// The latest one of the conversation of this turn.
pub const latest_person_message = postgres.latest_person_message

/// The latest input receipt. Only an authenticated first-party receipt can have
/// an author and return the original body before attachment lines.
pub type Input {
  Input(author: Option(String), body: String, in_turn: Bool)
}

pub fn latest_input(
  database: pog.Connection,
  turn_id: String,
) -> Result(Option(Input), storage.Failure) {
  use found <- result.map(postgres.latest_input(database, turn_id))
  case found {
    Some(row) -> Some(Input(row.personal_author, row.body, row.in_turn))
    None -> None
  }
}

/// A matching first-party opening without attachments, never a correction.
pub const personal_opening = postgres.personal_opening

/// Mark the input only when its receipt was newly written, in the same
/// transaction holding the session lock and before committing the opening.
pub fn mark_personal_chat(
  transaction: pog.Connection,
  session_id session_id: String,
  sequence sequence: Int,
  author author: String,
  bytes bytes: Int,
) -> Result(Nil, storage.Failure) {
  postgres.mark_personal_chat(transaction, session_id, sequence, author, bytes)
}

/// The sequence of the message that was already stored under this request key.
pub const received = postgres.received

/// May be repeated.
pub fn mark_seen(
  database: pog.Connection,
  session_id: String,
  mark: String,
) -> Result(Nil, storage.Failure) {
  postgres.mark_seen(database, session_id, mark)
}

fn phase(phase: postgres.Phase) -> Phase {
  case phase {
    postgres.Running -> Running
    postgres.Waiting -> Waiting
    postgres.Stopping -> Stopping
    postgres.Stopped -> Stopped
    postgres.Done -> Done
    postgres.Failed -> Failed
  }
}

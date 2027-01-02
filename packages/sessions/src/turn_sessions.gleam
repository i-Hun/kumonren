//// Public entry for the sessions and opening messages of turns.
//// `sessions` is the entry for one conversation.

import gleam/dict.{type Dict}
import gleam/result
import pog
import sessions/stop_turn/postgres as stop
import sessions/turn_sessions/postgres
import storage

/// The request key and text of the message that opened a claimed turn.
pub const message = postgres.message

/// Automated turns only, with their session, opening sequence and request key.
pub const automated = postgres.automated

/// The session and opening sequence of each named automated turn.
pub const automated_openings = postgres.automated_openings

/// Whether an opening still exists and has not been undone. Hold the session
/// lock if using this to authorize a write.
pub const opening_kept = postgres.opening_kept

/// For containment, in the transaction that locks the chosen agent.
pub const lock_conversations = stop.lock_conversations

pub const running = stop.running

pub const contain = stop.contain

pub const pending_stops = stop.pending

/// The session id by turn id, one query for all. A turn that no session has is
/// not in it.
pub fn read(
  database: pog.Connection,
  turn_ids: List(String),
) -> Result(Dict(String, String), storage.Failure) {
  postgres.sessions_of(database, turn_ids) |> result.map(dict.from_list)
}

/// The message that opened each of these turns, by turn id. A turn of another
/// session is not in it.
pub fn openings(
  database: pog.Connection,
  session_id: String,
  turn_ids: List(String),
) -> Result(Dict(String, String), storage.Failure) {
  postgres.openings(database, session_id, turn_ids)
  |> result.map(dict.from_list)
}

/// The sandbox where new turns of a session work. Empty without a session.
pub const sandbox = postgres.sandbox

/// Whether a turn or a launcher call may still change the files of the sandbox.
pub const sandbox_busy = postgres.sandbox_busy

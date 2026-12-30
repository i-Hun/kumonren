//// Whether something from outside has reached a session. What the agent wants
//// to keep for later then waits for a yes of its person.

import gleam/bool
import gleam/list
import gleam/option
import gleam/result
import gleam/string
import history
import hub/context.{type Context}
import hub/file_api
import hub/memory_consent
import pog
import sessions

/// The history that says whether a session is clean was not read.
pub type Unread {
  SessionUnread(sessions.Refusal)
  TurnUnread(history.Refusal)
}

pub fn detail(unread: Unread) -> String {
  case unread {
    SessionUnread(refusal) -> string.inspect(refusal)
    TurnUnread(refusal) -> string.inspect(refusal)
  }
}

/// Every turn of the session so far. A history that cannot be read is never
/// clean.
pub fn reached(context: Context, session_id: String) -> Result(Bool, Unread) {
  read(
    context.turns,
    context.history,
    session_id,
    memory_consent.brings_outside,
  )
}

/// Skill changes also count attachments. On the write path, pass the
/// transaction that holds the live claim, so inbox and journal reads share it.
pub fn for_skill(
  database: pog.Connection,
  session_id: String,
) -> Result(Bool, Unread) {
  read(
    sessions.postgres_turns(database),
    history.postgres(database),
    session_id,
    fn(text) { memory_consent.brings_outside(text) || file_api.has_files(text) },
  )
}

fn read(
  turns: sessions.TurnStore,
  store: history.HistoryStore,
  session_id: String,
  brings_outside: fn(String) -> Bool,
) -> Result(Bool, Unread) {
  use entries <- result.try(
    sessions.read_session(turns, session_id:) |> result.map_error(SessionUnread),
  )
  use <- bool.guard(
    list.any(entries, fn(entry) {
      // Copied text has no journal to establish where it came from.
      option.is_some(entry.copied)
      || {
        entry.correction != option.Some(sessions.Cancelled)
        && brings_outside(entry.text)
      }
    }),
    Ok(True),
  )
  list.filter_map(entries, fn(entry) {
    option.to_result(entry.turn, Nil) |> result.map(fn(turn) { turn.turn_id })
  })
  |> of_turns(store, _)
}

fn of_turns(
  store: history.HistoryStore,
  turns: List(String),
) -> Result(Bool, Unread) {
  case turns {
    [] -> Ok(False)
    [turn_id, ..rest] -> {
      use events <- result.try(
        history.read_history(store, turn_id:) |> result.map_error(TurnUnread),
      )
      case memory_consent.outside(list.map(events, fn(one) { one.event })) {
        True -> Ok(True)
        False -> of_turns(store, rest)
      }
    }
  }
}

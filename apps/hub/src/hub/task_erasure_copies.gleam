//// Remove a member's corrections without deleting another member's session.

import gleam/bool
import gleam/list
import gleam/result
import gleam/set
import history
import pog
import session_erasure
import storage
import task_erasure

/// False means a turn is still working or an opening won the race. The caller
/// rolls back and repeats Stop before trying erasure again.
pub fn remove(
  tx: pog.Connection,
  person: String,
  sessions: List(String),
) -> Result(Bool, storage.Failure) {
  use Nil <- result.try(session_erasure.lock(tx, sessions))
  use busy <- result.try(session_erasure.unfinished(tx, sessions))
  use <- bool.guard(busy != [], Ok(False))
  use copies <- result.try(task_erasure.comments(tx, person))
  use <- bool.guard(copies == [], Ok(True))
  let locked = set.from_list(sessions)
  let safe = list.all(copies, fn(copy) { set.contains(locked, copy.0) })
  use <- bool.guard(!safe, Ok(False))
  use turns <- result.try(session_erasure.corrections(tx, copies))
  // Journals are immutable. Only ones that actually took the input go.
  use <- bool.guard(turns == [], Ok(True))
  history.erase(tx, turns) |> result.replace(True)
}

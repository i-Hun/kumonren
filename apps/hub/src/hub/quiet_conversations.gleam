//// Which conversations have been quiet for the period of retention, and their
//// erasure: one pass after another while a pass deletes any and time is left.

import audit
import ffi
import files
import gleam/bool
import gleam/list
import gleam/result
import gleam/set
import hub/erase.{type Failure, Busy, NotStored, Refused, UnknownPerson}
import pog
import session_erasure
import sessions
import storage
import usage_requests

/// How many messages-only conversations one pass lists.
pub const pass_limit = 200

/// How long one run may take, from the start of its task: the lease of the
/// maintenance worker is 300 seconds, and the last minute goes to closing the
/// attempt.
pub const run_ms = 240_000

/// Deletes conversations in which nothing has happened for this many days,
/// starting none after `for_ms`: a later run takes the rest. Returns how many
/// went, or the first failure after the others of its pass have been tried.
pub fn erase(
  database: pog.Connection,
  days days: Int,
  for_ms for_ms: Int,
) -> Result(Int, Failure) {
  let turns = sessions.postgres_turns(database)
  passes(database, turns, days, ffi.monotonic_ms() + for_ms, 0)
}

fn passes(
  database: pog.Connection,
  turns: sessions.TurnStore,
  days: Int,
  deadline: Int,
  erased: Int,
) -> Result(Int, Failure) {
  use candidates <- result.try(
    quiet(database, days) |> result.map_error(NotStored),
  )
  // All are tried: one bad conversation must not keep the ones after it.
  let #(deleted, outcome) = {
    use #(deleted, outcome), id <- list.fold(candidates, #(0, Ok(Nil)))
    // Past the lease another copy of the hub runs the job as well.
    use <- bool.guard(ffi.monotonic_ms() >= deadline, #(deleted, outcome))
    case erase.conversation(database, turns, id, by: audit.Installation) {
      Ok(Nil) -> #(deleted + 1, outcome)
      // It woke up meanwhile.
      Error(Busy) -> #(deleted, outcome)
      Error(NotStored(_) as failure)
      | Error(Refused(_) as failure)
      | Error(UnknownPerson as failure) -> #(
        deleted,
        result.try(outcome, fn(_) { Error(failure) }),
      )
    }
  }
  use Nil <- result.try(outcome)
  // Not the size of the pass: what stays may fill a part of the next one. A pass
  // that deletes none would only list the same again.
  case deleted > 0 && ffi.monotonic_ms() < deadline {
    True -> passes(database, turns, days, deadline, erased + deleted)
    False -> Ok(erased + deleted)
  }
}

/// A file is as much a sign of life as a message. One may also be all that a
/// conversation has.
fn quiet(
  database: pog.Connection,
  days: Int,
) -> Result(List(String), storage.Failure) {
  use messages <- result.try(session_erasure.quiet(
    database,
    older_than_days: days,
    limit: pass_limit,
  ))
  use ages <- result.try(files.ages(database, older_than_days: days))
  let #(old, fresh) = list.partition(ages, fn(age) { age.quiet })
  let fresh = set.from_list(list.map(fresh, fn(age) { age.session_id }))
  let old = list.map(old, fn(age) { age.session_id })
  use known <- result.try(session_erasure.known(database, old))
  let known = set.from_list(known)
  // A conversation of a proposal has neither a message nor a file.
  use proposals <- result.map(usage_requests.quiet_proposals(database, days))
  list.filter(messages, fn(id) { !set.contains(fresh, id) })
  |> list.append(list.filter(old, fn(id) { !set.contains(known, id) }))
  |> list.append(proposals)
  |> list.unique
}

//// The conversation whose key pays for a request and ends it. An executor has no
//// key of its own, so while its split is open the one of the lead counts for it

import delegation
import gleam/bool
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/set
import pog
import session_task
import storage

pub fn of(
  database: pog.Connection,
  session_id: String,
) -> Result(String, storage.Failure) {
  use split <- result.try(delegation.of_part(database, session_id))
  of_read(database, session_id, split)
}

/// `of` for a caller that has just read the split of this conversation.
pub fn of_read(
  database: pog.Connection,
  session_id: String,
  split: Option(delegation.Split),
) -> Result(String, storage.Failure) {
  paying(database, session_id, split, None, set.new())
}

fn paying(
  database: pog.Connection,
  session: String,
  split: Option(delegation.Split),
  via: Option(String),
  seen: set.Set(String),
) -> Result(String, storage.Failure) {
  use <- bool.guard(
    set.contains(seen, session),
    Error(storage.Defect("cyclic split")),
  )
  case split {
    Some(split) if !split.closed -> {
      use attempt <- result.try(delegation.expected(database, session))
      // A stored child names the exact parent turn, not a later continuation
      // or a person's message in that conversation.
      use bound <- result.try(case via, attempt {
        None, _ -> Ok(True)
        Some(turn), "" -> {
          use first <- result.map(session_task.opening(database, session, 1))
          first == Some(turn)
        }
        Some(turn), _ -> Ok(turn == attempt)
      })
      use <- bool.guard(!bound, Ok(session))
      use active <- result.try(session_task.active_executor(
        database,
        session,
        attempt,
      ))
      use <- bool.guard(!active, Ok(session))
      use above <- result.try(delegation.of_part(
        database,
        split.lead_session_id,
      ))
      paying(
        database,
        split.lead_session_id,
        above,
        Some(split.lead_turn_id),
        set.insert(seen, session),
      )
    }
    Some(_) | None -> Ok(session)
  }
}

//// Take the lead lock before the split, as for finish and control. An old
//// board observation must never announce a successor or close its group.

import delegation
import gleam/bool
import gleam/result
import gleam/string
import history
import hub/split_guard.{type Unread, Unread}
import pog
import session_task
import sessions
import storage
import wisp

pub fn send(
  database: pog.Connection,
  split: delegation.Split,
  part: delegation.Part,
  kind: String,
  text: String,
) -> Result(Nil, Unread) {
  use tx <- storage.transaction(database, split_guard.unread)
  use _ <- result.try(
    session_task.lock(tx, split.lead_session_id)
    |> result.map_error(split_guard.unread),
  )
  use #(generation, _) <- result.try(
    delegation.lock_group(tx, split.lead_turn_id, split.call_id)
    |> result.map_error(split_guard.unread),
  )
  use <- bool.guard(generation != split.generation, Ok(Nil))
  use id <- result.try(
    delegation.expected(tx, part.session_id)
    |> result.map_error(split_guard.unread),
  )
  // Preserve the exact key and body of pre-upgrade receipts.
  let key = delegation.notice_key(part.task_id, id, kind)
  let label = case id {
    "" -> ""
    turn -> " attempt " <> turn
  }
  let data =
    history.executor_notice_opening
    <> part.task_id
    <> label
    <> " "
    <> kind
    <> ":\n> "
    <> string.replace(text, "\n", "\n> ")
  case
    sessions.notify_executor(
      tx,
      split.lead_session_id,
      split.lead_turn_id,
      key,
      data,
    )
  {
    Ok(Nil) -> Ok(Nil)
    Error(refusal) -> {
      // A used key means that the lead has this notice already. A later change,
      // such as a quarantine of the executor, does not rewrite what it read.
      use <- bool.guard(
        refusal == sessions.TurnFinished || refusal == sessions.RequestKeyReused,
        Ok(Nil),
      )
      wisp.log_warning("split: not delivered: " <> string.inspect(refusal))
      Error(Unread)
    }
  }
}

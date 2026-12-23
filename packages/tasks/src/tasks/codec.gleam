//// The names that statuses, reasons and answers have in the tables. Pure.

import gleam/option.{type Option, None, Some}
import gleam/result
import tasks/domain.{
  type Answer, type BlockReason, type Ending, type Status, Accepted, Blocked,
  BlockedBy, Cancelled, Done, Finished, NeedsInput, NoAccess, Ready, Released,
  Review, Running, SentBack, Todo, Transient, Unblocked,
}

pub fn status_to_text(status: Status) -> String {
  case status {
    Todo -> "todo"
    Ready -> "ready"
    Running -> "running"
    Blocked -> "blocked"
    Review -> "review"
    Done -> "done"
    Cancelled -> "cancelled"
  }
}

pub fn status_from_text(text: String) -> Result(Status, Nil) {
  case text {
    "todo" -> Ok(Todo)
    "ready" -> Ok(Ready)
    "running" -> Ok(Running)
    "blocked" -> Ok(Blocked)
    "review" -> Ok(Review)
    "done" -> Ok(Done)
    "cancelled" -> Ok(Cancelled)
    _ -> Error(Nil)
  }
}

pub fn reason_to_text(reason: BlockReason) -> String {
  case reason {
    NeedsInput -> "needs_input"
    NoAccess -> "no_access"
    Transient -> "transient"
  }
}

pub fn reason_from_text(text: String) -> Result(BlockReason, Nil) {
  case text {
    "needs_input" -> Ok(NeedsInput)
    "no_access" -> Ok(NoAccess)
    "transient" -> Ok(Transient)
    _ -> Error(Nil)
  }
}

pub fn answer_to_text(answer: Answer) -> String {
  case answer {
    Unblocked -> "unblocked"
    Accepted -> "accepted"
    SentBack -> "sent_back"
  }
}

pub fn answer_from_text(text: String) -> Result(Answer, Nil) {
  case text {
    "unblocked" -> Ok(Unblocked)
    "accepted" -> Ok(Accepted)
    "sent_back" -> Ok(SentBack)
    _ -> Error(Nil)
  }
}

/// The outcome of a claim for an end that the worker chose.
pub fn outcome_of(ending: Ending) -> String {
  case ending {
    Finished -> "finished"
    BlockedBy(..) -> "blocked"
    Released -> "released"
  }
}

/// How a claim ended by its worker, from the columns of the claim. An expired
/// or cancelled claim was not ended by its worker.
pub fn ending_from_text(
  outcome: Option(String),
  reason: Option(String),
  note: Option(String),
) -> Result(Option(Ending), Nil) {
  case outcome, reason, note {
    None, _, _ | Some("expired"), _, _ | Some("cancelled"), _, _ -> Ok(None)
    Some("finished"), _, _ -> Ok(Some(Finished))
    Some("released"), _, _ -> Ok(Some(Released))
    Some("blocked"), Some(reason), Some(note) ->
      reason_from_text(reason)
      |> result.map(fn(reason) { Some(BlockedBy(reason:, note:)) })
    _, _, _ -> Error(Nil)
  }
}

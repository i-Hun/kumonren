//// The names that statuses, reasons and answers have in the tables. Pure.

import gleam/option.{type Option, None, Some}
import gleam/result
import tasks/domain.{
  type Answer, type BlockReason, type Ending, type Status, Accepted, Blocked,
  BlockedBy, Cancelled, Done, Finished, NeedsInput, NoAccess, Ready, Released,
  Review, Running, SentBack, Todo, Transient, Unblocked,
}

/// Why columns of the tables name nothing that this module knows.
pub type CodecError {
  UnknownStatus(text: String)
  UnknownReason(text: String)
  UnknownAnswer(text: String)
  UnknownOutcome(text: String)
  /// A blocked claim holds a reason and a note.
  BlockedWithoutReason
}

/// The word in the table.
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

/// The word has to be exactly one that `status_to_text` writes.
pub fn status_from_text(text: String) -> Result(Status, CodecError) {
  case text {
    "todo" -> Ok(Todo)
    "ready" -> Ok(Ready)
    "running" -> Ok(Running)
    "blocked" -> Ok(Blocked)
    "review" -> Ok(Review)
    "done" -> Ok(Done)
    "cancelled" -> Ok(Cancelled)
    _ -> Error(UnknownStatus(text))
  }
}

/// The word in the table.
pub fn reason_to_text(reason: BlockReason) -> String {
  case reason {
    NeedsInput -> "needs_input"
    NoAccess -> "no_access"
    Transient -> "transient"
  }
}

/// The word has to be exactly one that `reason_to_text` writes.
pub fn reason_from_text(text: String) -> Result(BlockReason, CodecError) {
  case text {
    "needs_input" -> Ok(NeedsInput)
    "no_access" -> Ok(NoAccess)
    "transient" -> Ok(Transient)
    _ -> Error(UnknownReason(text))
  }
}

/// The word in the table.
pub fn answer_to_text(answer: Answer) -> String {
  case answer {
    Unblocked -> "unblocked"
    Accepted -> "accepted"
    SentBack -> "sent_back"
  }
}

/// The word has to be exactly one that `answer_to_text` writes.
pub fn answer_from_text(text: String) -> Result(Answer, CodecError) {
  case text {
    "unblocked" -> Ok(Unblocked)
    "accepted" -> Ok(Accepted)
    "sent_back" -> Ok(SentBack)
    _ -> Error(UnknownAnswer(text))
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
  code: Option(String),
) -> Result(Option(Ending), CodecError) {
  case outcome, reason, note {
    None, _, _ | Some("expired"), _, _ | Some("cancelled"), _, _ -> Ok(None)
    Some("finished"), _, _ -> Ok(Some(Finished))
    Some("released"), _, _ -> Ok(Some(Released))
    Some("blocked"), Some(reason), Some(note) ->
      reason_from_text(reason)
      |> result.map(fn(reason) { Some(BlockedBy(reason:, note:, code:)) })
    Some("blocked"), _, _ -> Error(BlockedWithoutReason)
    Some(outcome), _, _ -> Error(UnknownOutcome(outcome))
  }
}

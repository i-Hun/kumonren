//// The history of one claim. Pure, as `domain` is.

import gleam/option.{type Option}
import tasks/domain

/// One claim of a task: what it produced and what the owner said.
pub type Attempted {
  Attempted(
    claim_no: Int,
    worker_id: String,
    result: Option(String),
    note: Option(String),
    /// Set if the note is one of the hub's own notices.
    note_code: Option(String),
    answer: Option(domain.Answer),
    model: Option(String),
    verification_turn: Option(String),
    review_turn: Option(String),
  )
}

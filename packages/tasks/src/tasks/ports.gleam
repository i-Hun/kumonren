//// What this module needs from the outside. A port is a record of functions;
//// tests pass a fake, the application passes an adapter.

import gleam/option.{type Option}
import tasks/attempted
import tasks/domain

/// Why the store did not do a step.
pub type StoreError {
  /// A rule refused the call. Nothing was written.
  Refused(domain.Refusal)
  /// Not stored, or unknown. Every call is safe to repeat.
  StoreUnavailable
  /// A defect. Sending again will not help.
  StoreDefect(detail: String)
}

/// The stored result and, for a team turn, its public answer.
pub type Submission {
  Submission(result: String, reply: Option(Reply))
}

pub type Reply {
  Reply(
    origin: Int,
    session_id: String,
    turn_id: String,
    starter: String,
    text: String,
  )
}

/// The exact submission and automated opening answers checked by the hub.
pub type ReviewProof {
  ReviewProof(
    body: String,
    submission: String,
    verification: Option(String),
    review: Option(String),
  )
}

/// A relative position in the column that the caller saw.
pub type Reorder {
  Reorder(
    board_id: String,
    task_id: String,
    column: String,
    anchor: String,
    side: String,
    request_key: String,
  )
}

/// Each change decides under the lock of the task, by the rules of `domain`.
pub type Store {
  Store(
    create: fn(domain.NewTask) -> Result(domain.Step, StoreError),
    /// The board id and the task id.
    get: fn(String, String) -> Result(domain.Task, StoreError),
    /// The board id and whether to read the full board.
    list: fn(String, Bool) -> Result(List(domain.Task), StoreError),
    reorder: fn(Reorder) -> Result(domain.Step, StoreError),
    /// The board id and the task id.
    waiting_for: fn(String, String) -> Result(List(String), StoreError),
    change_link: fn(domain.Link, domain.LinkChange) ->
      Result(domain.Step, StoreError),
    claim: fn(domain.ClaimRequest) -> Result(domain.Lease, StoreError),
    /// The attempt and the new time to live in seconds.
    heartbeat: fn(domain.Attempt, Int) -> Result(domain.Lease, StoreError),
    /// The attempt, how it ends and its result.
    end_attempt: fn(domain.Attempt, domain.Ending, Option(Submission)) ->
      Result(domain.Step, StoreError),
    /// The attempt, the answer, its note and any automated verdicts.
    answer: fn(
      domain.Attempt,
      domain.Answer,
      Option(String),
      Option(ReviewProof),
    ) -> Result(domain.Step, StoreError),
    assign: fn(domain.Assignment) -> Result(domain.Step, StoreError),
    /// The board id and the task id.
    attempts: fn(String, String) ->
      Result(List(attempted.Attempted), StoreError),
    /// The assignee. Gives board ids with task ids.
    running: fn(String) -> Result(List(#(String, String)), StoreError),
    /// The board id and the task id.
    cancel: fn(String, String) -> Result(domain.Step, StoreError),
  )
}

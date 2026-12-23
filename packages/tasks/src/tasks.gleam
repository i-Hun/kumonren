//// Public entry of the tasks module. Other packages import only this file.
////
//// A board holds tasks. A task may wait for parent tasks of the same board,
//// and one worker at a time runs it under a lease. The types are repeated in
//// `tasks/domain`, because the slices cannot import this file.
////
//// Statuses: `todo` (waits for unfinished parents), `ready`, `running`,
//// `blocked`, `review`, `done`, `cancelled`. `done` and `cancelled` are final.
////
//// Actors: the owner of the board, the worker (holder of the current claim)
//// and the system (this module itself). Every move that is not listed here is
//// refused.
////
//// | From | To | Who | By |
//// |---|---|---|---|
//// | todo | ready | system | no unfinished parent is left |
//// | ready | todo | system | an unfinished parent is added |
//// | running | ready | system | the lease expired, seen at the next claim |
//// | ready | running | worker | `claim` |
//// | running | ready | worker | `release` |
//// | running | blocked | worker | `block`, with a reason and a note |
//// | running | done | worker | `finish` of a task without `review_required` |
//// | running | review | worker | `finish` of a task with `review_required` |
//// | blocked | ready or todo | owner | `unblock` |
//// | review | done | owner | `accept` |
//// | review | ready or todo | owner | `send_back` |
//// | todo, ready, running, blocked, review | cancelled | owner | `cancel` |
////
//// A worker can never skip review. Where the owner returns a task, it is
//// `todo` if a parent is unfinished, else `ready`. A cancelled parent is not
//// done: its children wait until the link is removed.
//// Block reasons, only a worker blocks: `needs_input` (a person has to say
//// something), `no_access` (a right or a credential is missing), `transient`
//// (something outside failed and may work later). Each comes with a note.
////
//// This module does not authenticate anybody. `heartbeat`, `finish`, `block`
//// and `release` are bound to the claim number, not to `worker_id`: whoever
//// calls them has to check who the worker is.
//// Identifiers are 1..128 characters from `A-Za-z0-9-_.:/`. Task ids and claim
//// keys are unique across all boards, so the hub has to generate them: `create`
//// with an id of another board answers `IdReused`, `claim` with its key
//// `ClaimKeyReused`. Reading or changing its task answers `UnknownTask`.
////
//// After `TryAgain` send the same call again. The owner's `claim_no` is the
//// attempt they saw: its earlier answer is `Repeated`, also after a newer
//// claim, and another answer to an old attempt is `StaleClaim`.

import gleam/option.{type Option}
import gleam/result
import pog
import tasks/adapters
import tasks/answer/handler as answer_handler
import tasks/cancel/handler as cancel_handler
import tasks/change_link/handler as change_link_handler
import tasks/claim/handler as claim_handler
import tasks/create/handler as create_handler
import tasks/domain
import tasks/end_attempt/handler as end_attempt_handler
import tasks/get/handler as get_handler
import tasks/heartbeat/handler as heartbeat_handler
import tasks/ports

pub type Status {
  Todo
  Ready
  Running
  Blocked
  Review
  Done
  Cancelled
}

pub type BlockReason {
  NeedsInput
  NoAccess
  Transient
}

pub type Block {
  Block(reason: BlockReason, note: String)
}

pub type Task {
  Task(
    task_id: String,
    title: String,
    body: String,
    review_required: Bool,
    status: Status,
    /// The number of the newest attempt, 0 before the first claim.
    claim_no: Int,
    block: Option(Block),
    parents: List(String),
  )
}

/// The right to run the task as attempt `claim_no` for `seconds` from now.
pub type Lease {
  Lease(claim_no: Int, seconds: Int)
}

/// A change that was written now, or was already written.
pub type Outcome {
  Applied
  Repeated
}

pub type Refusal {
  /// A value refused before it reached a table. The field is named.
  Invalid(field: String)
  UnknownTask
  /// The task id belongs to other content.
  IdReused
  /// The table of transitions has no such move.
  NotAllowed
  /// The link would make a task wait for itself.
  Cycle
  /// The attempt is not the current one, or its lease ended.
  StaleClaim
  /// The claim key belongs to another task or worker.
  ClaimKeyReused
  TryAgain
  Failed(detail: String)
}

pub type Store =
  ports.Store

pub fn postgres(db: pog.Connection) -> Store {
  adapters.store(db)
}

/// `task_id` is the request key: the same call again is `Repeated`, other
/// content is `IdReused`. The task starts as `todo` if a parent is not done,
/// else as `ready`.
pub fn create(
  store: Store,
  board_id board_id: String,
  task_id task_id: String,
  title title: String,
  body body: String,
  review_required review_required: Bool,
  parents parents: List(String),
) -> Result(Outcome, Refusal) {
  create_handler.handle(
    store,
    domain.NewTask(
      board_id:,
      task_id:,
      title:,
      body:,
      review_required:,
      parents:,
    ),
  )
  |> answered(outcome)
}

pub fn get(
  store: Store,
  board_id board_id: String,
  task_id task_id: String,
) -> Result(Task, Refusal) {
  get_handler.handle(store, board_id, task_id) |> answered(task)
}

/// The child has to be `todo` or `ready`. A link that exists is `Repeated`.
pub fn link(
  store: Store,
  board_id board_id: String,
  parent_id parent_id: String,
  child_id child_id: String,
) -> Result(Outcome, Refusal) {
  change_link_handler.handle(
    store,
    domain.Link(board_id:, parent_id:, child_id:),
    domain.Add,
  )
  |> answered(outcome)
}

/// The child has to be `todo` or `ready`. A link that is absent is `Repeated`.
pub fn unlink(
  store: Store,
  board_id board_id: String,
  parent_id parent_id: String,
  child_id child_id: String,
) -> Result(Outcome, Refusal) {
  change_link_handler.handle(
    store,
    domain.Link(board_id:, parent_id:, child_id:),
    domain.Remove,
  )
  |> answered(outcome)
}

/// Takes a `ready` task, or a `running` one whose lease expired. A repeat of
/// `claim_key` gives the same lease with the seconds that are left, or
/// `StaleClaim` when that lease is no longer the live one.
pub fn claim(
  store: Store,
  board_id board_id: String,
  task_id task_id: String,
  worker_id worker_id: String,
  claim_key claim_key: String,
  ttl_seconds ttl_seconds: Int,
) -> Result(Lease, Refusal) {
  claim_handler.handle(
    store,
    domain.ClaimRequest(
      board_id:,
      task_id:,
      worker_id:,
      claim_key:,
      ttl_seconds:,
    ),
  )
  |> answered(lease)
}

pub fn heartbeat(
  store: Store,
  board_id board_id: String,
  task_id task_id: String,
  claim_no claim_no: Int,
  ttl_seconds ttl_seconds: Int,
) -> Result(Lease, Refusal) {
  heartbeat_handler.handle(
    store,
    domain.Attempt(board_id:, task_id:, claim_no:),
    ttl_seconds,
  )
  |> answered(lease)
}

pub fn finish(
  store: Store,
  board_id board_id: String,
  task_id task_id: String,
  claim_no claim_no: Int,
) -> Result(Outcome, Refusal) {
  end(store, domain.Attempt(board_id:, task_id:, claim_no:), domain.Finished)
}

pub fn block(
  store: Store,
  board_id board_id: String,
  task_id task_id: String,
  claim_no claim_no: Int,
  reason reason: BlockReason,
  note note: String,
) -> Result(Outcome, Refusal) {
  end(
    store,
    domain.Attempt(board_id:, task_id:, claim_no:),
    domain.BlockedBy(reason: to_reason(reason), note:),
  )
}

pub fn release(
  store: Store,
  board_id board_id: String,
  task_id task_id: String,
  claim_no claim_no: Int,
) -> Result(Outcome, Refusal) {
  end(store, domain.Attempt(board_id:, task_id:, claim_no:), domain.Released)
}

pub fn unblock(
  store: Store,
  board_id board_id: String,
  task_id task_id: String,
  claim_no claim_no: Int,
) -> Result(Outcome, Refusal) {
  owner(store, domain.Attempt(board_id:, task_id:, claim_no:), domain.Unblocked)
}

pub fn accept(
  store: Store,
  board_id board_id: String,
  task_id task_id: String,
  claim_no claim_no: Int,
) -> Result(Outcome, Refusal) {
  owner(store, domain.Attempt(board_id:, task_id:, claim_no:), domain.Accepted)
}

pub fn send_back(
  store: Store,
  board_id board_id: String,
  task_id task_id: String,
  claim_no claim_no: Int,
) -> Result(Outcome, Refusal) {
  owner(store, domain.Attempt(board_id:, task_id:, claim_no:), domain.SentBack)
}

/// A worker that runs the task is refused from now on.
pub fn cancel(
  store: Store,
  board_id board_id: String,
  task_id task_id: String,
) -> Result(Outcome, Refusal) {
  cancel_handler.handle(store, board_id, task_id) |> answered(outcome)
}

fn end(
  store: Store,
  attempt: domain.Attempt,
  ending: domain.Ending,
) -> Result(Outcome, Refusal) {
  end_attempt_handler.handle(store, attempt, ending) |> answered(outcome)
}

fn owner(
  store: Store,
  attempt: domain.Attempt,
  answer: domain.Answer,
) -> Result(Outcome, Refusal) {
  answer_handler.handle(store, attempt, answer) |> answered(outcome)
}

fn answered(
  result: Result(a, ports.StoreError),
  to: fn(a) -> b,
) -> Result(b, Refusal) {
  result
  |> result.map(to)
  |> result.map_error(fn(error) {
    case error {
      ports.Refused(refusal) -> refused(refusal)
      ports.StoreUnavailable -> TryAgain
      ports.StoreDefect(detail:) -> Failed(detail:)
    }
  })
}

fn refused(refusal: domain.Refusal) -> Refusal {
  case refusal {
    domain.Invalid(field:) -> Invalid(field:)
    domain.UnknownTask -> UnknownTask
    domain.IdReused -> IdReused
    domain.NotAllowed -> NotAllowed
    domain.Cycle -> Cycle
    domain.StaleClaim -> StaleClaim
    domain.ClaimKeyReused -> ClaimKeyReused
  }
}

fn outcome(step: domain.Step) -> Outcome {
  case step {
    domain.Apply -> Applied
    domain.AlreadyDone -> Repeated
  }
}

fn lease(lease: domain.Lease) -> Lease {
  Lease(claim_no: lease.claim_no, seconds: lease.seconds)
}

fn task(task: domain.Task) -> Task {
  Task(
    task_id: task.task_id,
    title: task.title,
    body: task.body,
    review_required: task.review_required,
    status: status(task.status),
    claim_no: task.claim_no,
    block: option.map(task.block, fn(block) {
      Block(reason: reason(block.0), note: block.1)
    }),
    parents: task.parents,
  )
}

fn status(status: domain.Status) -> Status {
  case status {
    domain.Todo -> Todo
    domain.Ready -> Ready
    domain.Running -> Running
    domain.Blocked -> Blocked
    domain.Review -> Review
    domain.Done -> Done
    domain.Cancelled -> Cancelled
  }
}

fn reason(reason: domain.BlockReason) -> BlockReason {
  case reason {
    domain.NeedsInput -> NeedsInput
    domain.NoAccess -> NoAccess
    domain.Transient -> Transient
  }
}

fn to_reason(reason: BlockReason) -> domain.BlockReason {
  case reason {
    NeedsInput -> domain.NeedsInput
    NoAccess -> domain.NoAccess
    Transient -> domain.Transient
  }
}

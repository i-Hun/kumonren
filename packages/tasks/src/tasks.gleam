//// Public entry of the tasks module. `task_assignments` holds the calls about
//// assignees and attempts; other packages import only these two files.
////
//// A board holds tasks. A task may wait for parent tasks of the same board,
//// and one worker at a time runs it under a lease. The types are repeated in
//// `tasks/domain`, because the slices cannot import this file.
////
//// Statuses: `todo` (waits for unfinished parents), `ready`, `running`,
//// `blocked`, `review`, `done`, `cancelled`. `done` and `cancelled` are final.
//// Who may move a task from which status to which: `tasks/domain`.
////
//// This module does not authenticate anybody. `heartbeat`, `finish`, `block`
//// and `release` are bound to the claim number, not to `worker_id`: whoever
//// calls them has to check who the worker is.
//// Identifiers are 1..128 characters from `A-Za-z0-9-_.:/`; an assignee is any
//// 1..128 characters. Task ids and claim keys are unique across all boards, so
//// the hub has to generate them: `create` with an id of another board answers
//// `IdReused`, `claim` with its key `ClaimKeyReused`. Reading or changing its
//// task answers `UnknownTask`.
////
//// After `TryAgain` send the same call again. The owner's `claim_no` is the
//// attempt they saw: its earlier answer is `Repeated`, also after a newer
//// claim, and another answer to an old attempt is `StaleClaim`.

import audit
import gleam/list
import gleam/option.{type Option, None}
import pog
import storage
import tasks/adapters
import tasks/answer/handler as answer
import tasks/cancel/handler as cancel_handler
import tasks/change_link/handler as change_link_handler
import tasks/claim/handler as claim_handler
import tasks/create/handler as create_handler
import tasks/domain
import tasks/end_attempt/handler as end_attempt_handler
import tasks/get/handler as get_handler
import tasks/heartbeat/handler as heartbeat_handler
import tasks/list/handler as list_handler
import tasks/ports
import tasks/postgres as shared
import tasks/waiting_for/handler as waiting_for_handler

/// What a task is now. The head of this file says what each status means.
pub type Status {
  Todo
  Ready
  Running
  Blocked
  Review
  Done
  Cancelled
}

/// Why a worker cannot go on: a person has to say something, a right or a
/// credential is missing, or something outside failed and may work later.
pub type BlockReason {
  NeedsInput
  NoAccess
  Transient
}

/// What the worker said when it blocked the task.
pub type Block {
  Block(reason: BlockReason, note: String)
}

/// One task with all that a board shows of it.
pub type Task {
  Task(
    task_id: String,
    title: String,
    body: String,
    acceptance: domain.Acceptance,
    status: Status,
    /// The number of the newest attempt, 0 before the first claim.
    claim_no: Int,
    block: Option(Block),
    parents: List(String),
    assignee: Option(String),
    /// How many times the assignment changed.
    assignment_no: Int,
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

/// Why nothing was done. After `TryAgain` the outcome may be unknown.
pub type Refusal {
  /// A value refused before it reached a table. The field is named.
  Invalid(field: String)
  UnknownTask
  /// The task id belongs to other content.
  IdReused
  /// The table of transitions has no such move, or the caller saw an older
  /// assignment.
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

/// Its functions are for this module; other packages only pass it on.
pub type Store =
  ports.Store

/// Records nothing in the action log.
pub fn postgres(db: pog.Connection) -> Store {
  adapters.store(db, shared.Unrecorded, fn(_, _, _, _, _) { Ok(Nil) })
}

/// Every applied change but a heartbeat writes one `audit.action` of `actor` in
/// its transaction, with codes only.
pub fn postgres_recorded(
  db: pog.Connection,
  actor actor: audit.Actor,
) -> Store {
  adapters.store(db, shared.Recorded(actor), fn(_, _, _, _, _) { Ok(Nil) })
}

/// Where an attempt has brought its card, when somebody waits for that.
pub type Reached {
  ReachedDone
  /// The result waits for `accept` or `send_back`.
  ReachedReview
  ReachedBlocked
}

/// `postgres_recorded`, which also tells of every attempt that makes its card
/// `done`, `review` or `blocked`: the board, the task, the attempt and which of
/// the three. `tell` runs in the transaction of the change, so what it writes is
/// stored together with it, and its failure keeps the card as it was.
pub fn postgres_telling(
  db: pog.Connection,
  actor actor: audit.Actor,
  tell tell: fn(pog.Connection, String, String, Int, Reached) ->
    Result(Nil, storage.Failure),
) -> Store {
  use tx, board_id, task_id, claim_no, status <- adapters.store(
    db,
    shared.Recorded(actor),
  )
  let call = fn(reached) { tell(tx, board_id, task_id, claim_no, reached) }
  case status {
    domain.Done -> call(ReachedDone)
    domain.Review -> call(ReachedReview)
    domain.Blocked -> call(ReachedBlocked)
    domain.Todo | domain.Ready | domain.Running | domain.Cancelled -> Ok(Nil)
  }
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
  acceptance acceptance: domain.Acceptance,
  parents parents: List(String),
  assignee assignee: Option(String),
) -> Result(Outcome, Refusal) {
  create_handler.handle(
    store,
    domain.NewTask(
      board_id:,
      task_id:,
      title:,
      body:,
      acceptance:,
      parents:,
      assignee:,
    ),
  )
  |> answered(outcome)
}

/// A task of another board is `UnknownTask`.
pub fn get(
  store: Store,
  board_id board_id: String,
  task_id task_id: String,
) -> Result(Task, Refusal) {
  get_handler.handle(store, board_id, task_id) |> answered(task)
}

/// Open ones oldest first, then closed ones newest first; at most 100.
pub fn list(
  store: Store,
  board_id board_id: String,
) -> Result(List(Task), Refusal) {
  list_handler.handle(store, board_id) |> answered(list.map(_, task))
}

/// The `todo` and `ready` tasks that wait for this one, all of them.
pub fn waiting_for(
  store: Store,
  board_id board_id: String,
  task_id task_id: String,
) -> Result(List(String), Refusal) {
  waiting_for_handler.handle(store, board_id, task_id)
  |> answered(fn(ids) { ids })
}

/// The child has to be `todo` or `ready`. A link that exists is `Repeated`.
pub fn link(
  store: Store,
  board_id board_id: String,
  parent_id parent_id: String,
  child_id child_id: String,
) -> Result(Outcome, Refusal) {
  let link = domain.Link(board_id:, parent_id:, child_id:)
  change_link_handler.handle(store, link, domain.Add) |> answered(outcome)
}

/// The child has to be `todo` or `ready`. A link that is absent is `Repeated`.
pub fn unlink(
  store: Store,
  board_id board_id: String,
  parent_id parent_id: String,
  child_id child_id: String,
) -> Result(Outcome, Refusal) {
  let link = domain.Link(board_id:, parent_id:, child_id:)
  change_link_handler.handle(store, link, domain.Remove) |> answered(outcome)
}

/// Takes a `ready` task, or a `running` one whose lease expired. `assignee` is
/// the one that the caller saw. A repeat of `claim_key` gives the same lease with
/// the seconds that are left, or `StaleClaim` when it is no longer the live one.
pub fn claim(
  store: Store,
  board_id board_id: String,
  task_id task_id: String,
  worker_id worker_id: String,
  claim_key claim_key: String,
  ttl_seconds ttl_seconds: Int,
  assignee assignee: Option(String),
) -> Result(Lease, Refusal) {
  claim_handler.handle(
    store,
    domain.ClaimRequest(
      board_id:,
      task_id:,
      worker_id:,
      claim_key:,
      ttl_seconds:,
      assignee:,
    ),
  )
  |> answered(lease)
}

/// Sets the end of the lease to `ttl_seconds` from now, at most a day, also
/// when that is earlier. After `StaleClaim` the worker has to stop: the task
/// may be with another one.
pub fn heartbeat(
  store: Store,
  board_id board_id: String,
  task_id task_id: String,
  claim_no claim_no: Int,
  ttl_seconds ttl_seconds: Int,
) -> Result(Lease, Refusal) {
  let attempt = domain.Attempt(board_id:, task_id:, claim_no:)
  heartbeat_handler.handle(store, attempt, ttl_seconds) |> answered(lease)
}

/// A repeat is `Repeated` and keeps the first `result`, also if it brings another.
pub fn finish(
  store: Store,
  board_id board_id: String,
  task_id task_id: String,
  claim_no claim_no: Int,
  result result: Option(String),
) -> Result(Outcome, Refusal) {
  let attempt = domain.Attempt(board_id:, task_id:, claim_no:)
  end_attempt_handler.handle(store, attempt, domain.Finished, result)
  |> answered(outcome)
}

/// The attempt ends, and the task waits for `unblock`. `note` must not be
/// empty. The same reason and note again are `Repeated`.
pub fn block(
  store: Store,
  board_id board_id: String,
  task_id task_id: String,
  claim_no claim_no: Int,
  reason reason: BlockReason,
  note note: String,
) -> Result(Outcome, Refusal) {
  let attempt = domain.Attempt(board_id:, task_id:, claim_no:)
  let ending = domain.BlockedBy(reason: reason_to_domain(reason), note:)
  end_attempt_handler.handle(store, attempt, ending, None)
  |> answered(outcome)
}

/// Gives the task back as `ready` without a result, so that it can be claimed
/// again.
pub fn release(
  store: Store,
  board_id board_id: String,
  task_id task_id: String,
  claim_no claim_no: Int,
) -> Result(Outcome, Refusal) {
  let attempt = domain.Attempt(board_id:, task_id:, claim_no:)
  end_attempt_handler.handle(store, attempt, domain.Released, None)
  |> answered(outcome)
}

/// The owner lets a blocked task go on: it needs a new claim, and waits as
/// `todo` while a parent is not done.
pub fn unblock(
  store: Store,
  board_id board_id: String,
  task_id task_id: String,
  claim_no claim_no: Int,
) -> Result(Outcome, Refusal) {
  let attempt = domain.Attempt(board_id:, task_id:, claim_no:)
  answer.handle(store, attempt, domain.Unblocked, None) |> answered(outcome)
}

/// The owner takes the result of a task in `review`, which is then `done`.
/// Tasks that waited only for it become `ready`.
pub fn accept(
  store: Store,
  board_id board_id: String,
  task_id task_id: String,
  claim_no claim_no: Int,
) -> Result(Outcome, Refusal) {
  let attempt = domain.Attempt(board_id:, task_id:, claim_no:)
  answer.handle(store, attempt, domain.Accepted, None) |> answered(outcome)
}

/// A repeat is `Repeated` and keeps the first `note`, also if it brings another.
pub fn send_back(
  store: Store,
  board_id board_id: String,
  task_id task_id: String,
  claim_no claim_no: Int,
  note note: Option(String),
) -> Result(Outcome, Refusal) {
  let attempt = domain.Attempt(board_id:, task_id:, claim_no:)
  answer.handle(store, attempt, domain.SentBack, note) |> answered(outcome)
}

/// A worker that runs the task is refused from now on.
pub fn cancel(
  store: Store,
  board_id board_id: String,
  task_id task_id: String,
) -> Result(Outcome, Refusal) {
  cancel_handler.handle(store, board_id, task_id) |> answered(outcome)
}

/// Turns the answer of a slice into the public one, for the two public files.
@internal
pub fn answered(
  result: Result(a, ports.StoreError),
  to: fn(a) -> b,
) -> Result(b, Refusal) {
  case result {
    Ok(value) -> Ok(to(value))
    Error(ports.Refused(refusal)) -> Error(refused(refusal))
    Error(ports.StoreUnavailable) -> Error(TryAgain)
    Error(ports.StoreDefect(detail:)) -> Error(Failed(detail:))
  }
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

@internal
pub fn outcome(step: domain.Step) -> Outcome {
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
    acceptance: task.acceptance,
    status: status(task.status),
    claim_no: task.claim_no,
    block: option.map(task.block, fn(block) {
      Block(reason: reason(block.0), note: block.1)
    }),
    parents: task.parents,
    assignee: task.assignee,
    assignment_no: task.assignment_no,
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

fn reason_to_domain(reason: BlockReason) -> domain.BlockReason {
  case reason {
    NeedsInput -> domain.NeedsInput
    NoAccess -> domain.NoAccess
    Transient -> domain.Transient
  }
}

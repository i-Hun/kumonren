//// Task boards: `task_assignments` covers assignees and attempts, and
//// `task_comments` covers discussion and edits. See `tasks/domain` for moves:
//// `todo` waits for parents on the same board; `done` and `cancelled` are final.
//// A lease is exclusive. The caller authenticates the worker before heartbeat,
//// finish, block or release: they check the claim, not the worker id.
//// Identifiers use `A-Za-z0-9-_.:/`, 1..128 characters; assignees can use other
//// characters. Task ids and claim keys are globally unique. A different board
//// gets `IdReused`/`ClaimKeyReused` for reuse, `UnknownTask` for reads or edits.
//// After `TryAgain`, repeat the same request. An owner's answer to the attempt
//// they saw can repeat after a newer claim, but a different answer is stale.

import audit
import gleam/list
import gleam/option.{type Option, None}
import pog
import storage
import tasks/answer/handler as answer_handler
import tasks/cancel/handler as cancel_handler
import tasks/change_link/handler as links
import tasks/claim/handler as claim_handler
import tasks/create/handler as create_handler
import tasks/domain
import tasks/end_attempt/handler as end_attempt
import tasks/failure
import tasks/get/handler as get_handler
import tasks/heartbeat/handler as heartbeat_handler
import tasks/list/handler as list_handler
import tasks/persistence
import tasks/priority.{type Priority}
import tasks/reorder/handler as reorder_handler
import tasks/reorder/request as order
import tasks/submission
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
  /// `code` names the hub's own notice; written words have none.
  Block(reason: BlockReason, note: String, code: Option(String))
}

/// The notices the hub writes itself, to be shown in the reader's language.
pub type SystemNotice {
  ModelNotSelected
  ModelUnavailable
  /// The provider did not answer, also after the repeats of the hub.
  ModelNoAnswer
  AgentNeedsInput
  RunStopped
  ConversationUsed
  ConversationNotOpened
  ConversationDeleted
  FailedAfterActions
  AgentQuarantined
  CardFilesNotCopied
  /// By the code the hub gave it: the stop of an agent review or of a part.
  HubNotice(code: String)
}

@internal
pub fn notice_code(notice: SystemNotice) -> String {
  case notice {
    ModelNotSelected -> "model_not_selected"
    ModelUnavailable -> "model_unavailable"
    ModelNoAnswer -> "model_no_answer"
    AgentNeedsInput -> "agent_needs_input"
    RunStopped -> "run_stopped"
    ConversationUsed -> "conversation_used"
    ConversationNotOpened -> "conversation_not_opened"
    ConversationDeleted -> "conversation_deleted"
    FailedAfterActions -> "failed_after_actions"
    AgentQuarantined -> "agent_quarantined"
    CardFilesNotCopied -> "card_files_not_copied"
    HubNotice(code) -> code
  }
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
    /// Whether the running attempt's lease had ended at the time of the read.
    lease_expired: Bool,
    block: Option(Block),
    parents: List(String),
    assignee: Option(String),
    /// How many times the assignment changed.
    assignment_no: Int,
    comment_count: Int,
    /// The effective choice, frozen at the start of an attempt.
    model: Option(String),
    /// `card`, `setting`, `chat`, or absent with the model.
    model_source: Option(String),
    /// A new team card that opted into review by a configured agent.
    agent_review: Bool,
    priority: Priority,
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
  /// The task id or reorder key belongs to other content.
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

/// The pool or enclosing transaction and the effects to record with it.
pub type Store =
  persistence.Database

/// Records nothing in the action log.
pub fn postgres(database: pog.Connection) -> Store {
  persistence.Database(database, persistence.Unrecorded, persistence.Silent)
}

/// Every applied change but a heartbeat writes one `audit.action` of `actor` in
/// its transaction, with codes only.
pub fn postgres_recorded(
  database: pog.Connection,
  actor actor: audit.Actor,
) -> Store {
  let journal = persistence.Recorded(actor)
  persistence.Database(database, journal, persistence.Silent)
}

/// Where an attempt has brought its card, when somebody waits for that.
pub type Reached {
  ReachedDone
  /// The result waits for `accept` or `send_back`.
  ReachedReview
  ReachedBlocked
}

/// Like `postgres_recorded`, also telling the board, task and attempt when a
/// card reaches `done`, `review` or `blocked`. `tell` writes in the same
/// transaction; its failure keeps the card as it was.
pub fn postgres_telling(
  database: pog.Connection,
  actor actor: audit.Actor,
  tell tell: fn(pog.Connection, String, String, Int, Reached) ->
    Result(Nil, storage.Failure),
) -> Store {
  let send = fn(tx, board, task, claim, status) {
    case status {
      domain.Done -> tell(tx, board, task, claim, ReachedDone)
      domain.Review -> tell(tx, board, task, claim, ReachedReview)
      domain.Blocked -> tell(tx, board, task, claim, ReachedBlocked)
      domain.Todo | domain.Ready | domain.Running | domain.Cancelled -> Ok(Nil)
    }
  }
  let journal = persistence.Recorded(actor)
  persistence.Database(database, journal, persistence.Telling(send))
}

/// `task_id` is the request key: same content is `Repeated`, other content is
/// `IdReused`. A task starts `todo` if a parent is unfinished, else `ready`.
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
  create_card(
    store,
    board_id,
    task_id,
    title,
    body,
    acceptance,
    parents,
    assignee,
    None,
    None,
    priority.Normal,
  )
}

/// As `create`, with priority, explicit model and trusted chat model recorded
/// atomically as part of the original request.
pub fn create_card(
  store: Store,
  board_id board_id: String,
  task_id task_id: String,
  title title: String,
  body body: String,
  acceptance acceptance: domain.Acceptance,
  parents parents: List(String),
  assignee assignee: Option(String),
  model model: Option(String),
  chat_model chat_model: Option(String),
  priority priority: Priority,
) -> Result(Outcome, Refusal) {
  let task =
    domain.NewTask(
      board_id:,
      task_id:,
      title:,
      body:,
      acceptance:,
      parents:,
      assignee:,
      model:,
      chat_model:,
      priority:,
    )
  create_handler.handle(store.connection, store.journal, task)
  |> answered(outcome)
}

/// A task of another board is `UnknownTask`.
pub fn get(
  store: Store,
  board_id board_id: String,
  task_id task_id: String,
) -> Result(Task, Refusal) {
  get_handler.handle(store.connection, board_id, task_id) |> answered(task)
}

/// Open ones oldest first, then closed ones newest first; at most 100.
pub fn list(
  store: Store,
  board_id board_id: String,
) -> Result(List(Task), Refusal) {
  list_handler.handle(store.connection, board_id, full: False)
  |> answered(list.map(_, task))
}

/// All cards in board order, manual positions before creation order per column.
pub fn list_board(
  store: Store,
  board_id board_id: String,
) -> Result(List(Task), Refusal) {
  list_handler.handle(store.connection, board_id, full: True)
  |> answered(list.map(_, task))
}

/// Place a task `before` or `after` another card in the same column (`todo`
/// includes `ready`). A retry with the same key and payload is `Repeated`
/// even after either card moves elsewhere.
pub fn reorder(
  store: Store,
  board_id board_id: String,
  task_id task_id: String,
  column column: String,
  anchor anchor: String,
  side side: String,
  request_key request_key: String,
) -> Result(Outcome, Refusal) {
  let move = order.Reorder(board_id, task_id, column, anchor, side, request_key)
  reorder_handler.handle(store.connection, store.journal, move)
  |> answered(outcome)
}

/// The `todo` and `ready` tasks that wait for this one, all of them.
pub fn waiting_for(
  store: Store,
  board_id board_id: String,
  task_id task_id: String,
) -> Result(List(String), Refusal) {
  waiting_for_handler.handle(store.connection, board_id, task_id)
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
  links.handle(store.connection, store.journal, link, domain.Add)
  |> answered(outcome)
}

/// The child has to be `todo` or `ready`. A link that is absent is `Repeated`.
pub fn unlink(
  store: Store,
  board_id board_id: String,
  parent_id parent_id: String,
  child_id child_id: String,
) -> Result(Outcome, Refusal) {
  let link = domain.Link(board_id:, parent_id:, child_id:)
  links.handle(store.connection, store.journal, link, domain.Remove)
  |> answered(outcome)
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
  let request =
    domain.ClaimRequest(
      board_id:,
      task_id:,
      worker_id:,
      claim_key:,
      ttl_seconds:,
      assignee:,
      recover: None,
    )
  claim_handler.handle(store.connection, store.journal, request)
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
  heartbeat_handler.handle(store.connection, attempt, ttl_seconds)
  |> answered(lease)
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
  let submitted = option.map(result, submission.Submission(_, None))
  end(store, attempt, domain.Finished, submitted)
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
  block_noticed(store, board_id, task_id, claim_no, reason, note, None)
}

/// As `block`, for a note that may be one of the hub's own.
pub fn block_noticed(
  store: Store,
  board_id: String,
  task_id: String,
  claim_no: Int,
  reason: BlockReason,
  note: String,
  notice: Option(SystemNotice),
) -> Result(Outcome, Refusal) {
  let attempt = domain.Attempt(board_id:, task_id:, claim_no:)
  let code = option.map(notice, notice_code)
  let ending = domain.BlockedBy(reason: reason_to_domain(reason), note:, code:)
  end(store, attempt, ending, None)
}

/// Gives the task back as `ready` without a result, to be claimed again.
pub fn release(
  store: Store,
  board_id board_id: String,
  task_id task_id: String,
  claim_no claim_no: Int,
) -> Result(Outcome, Refusal) {
  let attempt = domain.Attempt(board_id:, task_id:, claim_no:)
  end(store, attempt, domain.Released, None)
}

fn end(
  store: Store,
  attempt: domain.Attempt,
  ending: domain.Ending,
  submitted: Option(submission.Submission),
) -> Result(Outcome, Refusal) {
  let persistence.Database(db, journal, tell) = store
  end_attempt.handle(db, journal, tell, attempt, ending, submitted)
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
  respond(store, attempt, domain.Unblocked, None)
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
  respond(store, attempt, domain.Accepted, None)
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
  respond(store, attempt, domain.SentBack, note)
}

fn respond(
  store: Store,
  attempt: domain.Attempt,
  decision: domain.Answer,
  note: Option(String),
) -> Result(Outcome, Refusal) {
  let persistence.Database(db, journal, tell) = store
  answer_handler.handle(db, journal, tell, attempt, decision, note)
  |> answered(outcome)
}

/// A worker that runs the task is refused from now on.
pub fn cancel(
  store: Store,
  board_id board_id: String,
  task_id task_id: String,
) -> Result(Outcome, Refusal) {
  cancel_handler.handle(store.connection, store.journal, board_id, task_id)
  |> answered(outcome)
}

/// Failure of a transaction that returns public refusals directly.
@internal
pub fn failure(error: storage.Failure) -> Refusal {
  case error {
    storage.Unavailable -> TryAgain
    storage.Constraint(name) -> Failed("constraint " <> name)
    storage.Defect(detail) -> Failed(detail)
  }
}

/// Turns the answer of a slice into the public one.
@internal
pub fn answered(
  result: Result(a, failure.Error),
  to: fn(a) -> b,
) -> Result(b, Refusal) {
  case result {
    Ok(value) -> Ok(to(value))
    Error(failure.Refused(refusal)) -> Error(refused(refusal))
    Error(failure.Unavailable) -> Error(TryAgain)
    Error(failure.Defect(detail:)) -> Error(Failed(detail:))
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

@internal
pub fn lease(lease: domain.Lease) -> Lease {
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
    lease_expired: task.lease_expired,
    block: option.map(task.block, fn(block) {
      Block(reason: reason(block.0), note: block.1, code: block.2)
    }),
    parents: task.parents,
    assignee: task.assignee,
    assignment_no: task.assignment_no,
    comment_count: task.comment_count,
    model: task.model,
    model_source: task.model_source,
    agent_review: task.agent_review,
    priority: task.priority,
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

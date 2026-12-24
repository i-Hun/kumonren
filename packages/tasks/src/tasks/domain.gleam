//// Rules of the tasks module. Pure: no database, clock, network or process.
//// The statuses and types are repeated in `tasks`, which the slices cannot
//// import.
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
//// | running | done | worker | `finish` of a task with `NoReview` |
//// | running | review | worker | `finish` of a task with `NeedsReview` |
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

import gleam/bool
import gleam/list
import gleam/option.{type Option, Some}
import gleam/result

/// What a task is now. `Done` and `Cancelled` are final.
pub type Status {
  Todo
  Ready
  Running
  Blocked
  Review
  Done
  Cancelled
}

/// Who makes a move. The caller of the module has checked who somebody is.
pub type Actor {
  Owner
  Worker
  System
}

/// What happened to a task. The table above says which status it leads to.
pub type Event {
  ParentsFinished
  ParentAdded
  LeaseExpired
  Claim
  Release
  Block
  Finish
  Unblock
  Accept
  SendBack
  Cancel
}

/// What a move depends on besides the status.
pub type Facts {
  Facts(parents: Parents, acceptance: Acceptance)
}

/// Whether the tasks that this one waits for are done.
pub type Parents {
  AllDone
  SomeUnfinished
}

/// Whether a person accepts the result of a task.
pub type Acceptance {
  NeedsReview
  NoReview
}

/// Why a worker cannot go on.
pub type BlockReason {
  NeedsInput
  NoAccess
  Transient
}

/// Why a rule says no.
pub type Refusal {
  /// A value refused before it reached a table. The field is named.
  Invalid(field: String)
  UnknownTask
  IdReused
  /// The table of transitions has no such move.
  NotAllowed
  /// The link would make a task wait for itself.
  Cycle
  StaleClaim
  ClaimKeyReused
}

/// A change that was written now, or was already written.
pub type Step {
  Apply
  AlreadyDone
}

/// `parents` are sorted and unique, see `checks.check_new_task`.
pub type NewTask {
  NewTask(
    board_id: String,
    task_id: String,
    title: String,
    body: String,
    acceptance: Acceptance,
    parents: List(String),
    assignee: Option(String),
  )
}

/// One task with all that a board shows of it.
pub type Task {
  Task(
    task_id: String,
    title: String,
    body: String,
    acceptance: Acceptance,
    status: Status,
    claim_no: Int,
    block: Option(#(BlockReason, String)),
    parents: List(String),
    assignee: Option(String),
    assignment_no: Int,
  )
}

/// The child waits until the parent is done.
pub type Link {
  Link(board_id: String, parent_id: String, child_id: String)
}

/// What to do with a link.
pub type LinkChange {
  Add
  Remove
}

/// A worker asks for a task. `claim_key` makes a repeat known.
pub type ClaimRequest {
  ClaimRequest(
    board_id: String,
    task_id: String,
    worker_id: String,
    claim_key: String,
    ttl_seconds: Int,
    /// The assignee that the caller saw.
    assignee: Option(String),
  )
}

/// Who a task is for, and whether a person accepts its result.
pub type Assignment {
  Assignment(
    board_id: String,
    task_id: String,
    /// The `assignment_no` that the caller saw.
    seen: Int,
    assignee: Option(String),
    acceptance: Acceptance,
  )
}

/// One claim of a task: what it produced and what the owner said.
pub type Attempted {
  Attempted(
    claim_no: Int,
    worker_id: String,
    result: Option(String),
    note: Option(String),
    answer: Option(Answer),
  )
}

/// The right of one claim to run the task, for so many seconds from now.
pub type Lease {
  Lease(claim_no: Int, seconds: Int)
}

/// Names one claim of one task.
pub type Attempt {
  Attempt(board_id: String, task_id: String, claim_no: Int)
}

/// How a worker ends its attempt.
pub type Ending {
  Finished
  BlockedBy(reason: BlockReason, note: String)
  Released
}

/// What the owner does with an attempt that is blocked or in review.
pub type Answer {
  Unblocked
  Accepted
  SentBack
}

/// The end of the lease compared with the clock of the database.
pub type LeaseState {
  WithinLease
  AfterLease
}

/// The task row, read after it was locked.
pub type Current {
  Current(
    status: Status,
    claim_no: Int,
    lease: LeaseState,
    parents: Parents,
    acceptance: Acceptance,
  )
}

/// Write the new status, or it was written before.
pub type Move {
  MoveTo(Status)
  Unchanged
}

/// The whole table of moves. Every other one is `NotAllowed`.
pub fn transition(
  status: Status,
  actor: Actor,
  event: Event,
  facts: Facts,
) -> Result(Status, Refusal) {
  let waiting = case facts.parents {
    SomeUnfinished -> Todo
    AllDone -> Ready
  }
  let finished = case facts.acceptance {
    NeedsReview -> Review
    NoReview -> Done
  }
  let by = fn(who: Actor, from: Status) { actor == who && status == from }
  let #(allowed, to) = case event {
    ParentsFinished -> #(by(System, Todo) && facts.parents == AllDone, Ready)
    ParentAdded -> #(by(System, Ready) && facts.parents == SomeUnfinished, Todo)
    LeaseExpired -> #(by(System, Running), Ready)
    Claim -> #(by(Worker, Ready), Running)
    Release -> #(by(Worker, Running), Ready)
    Block -> #(by(Worker, Running), Blocked)
    Finish -> #(by(Worker, Running), finished)
    Unblock -> #(by(Owner, Blocked), waiting)
    Accept -> #(by(Owner, Review), Done)
    SendBack -> #(by(Owner, Review), waiting)
    Cancel -> {
      let open = [Todo, Ready, Running, Blocked, Review]
      #(actor == Owner && list.contains(open, status), Cancelled)
    }
  }
  case allowed {
    True -> Ok(to)
    False -> Error(NotAllowed)
  }
}

/// What the moves need of a locked row.
pub fn facts(current: Current) -> Facts {
  Facts(parents: current.parents, acceptance: current.acceptance)
}

/// The claim holds the task: it is the newest, running and within its lease.
pub fn check_live(current: Current, claim_no: Int) -> Result(Nil, Refusal) {
  case
    current.status == Running
    && current.claim_no == claim_no
    && current.lease == WithinLease
  {
    True -> Ok(Nil)
    False -> Error(StaleClaim)
  }
}

/// `ended` is how this claim ended, if it did. The same end with the same
/// arguments is a repeat and changes nothing, whatever happened since.
pub fn end_attempt(
  current: Current,
  claim_no: Int,
  ended: Option(Ending),
  ending: Ending,
) -> Result(Move, Refusal) {
  use <- bool.guard(when: ended == Some(ending), return: Ok(Unchanged))
  use _ <- result.try(check_live(current, claim_no))
  let event = case ending {
    Finished -> Finish
    BlockedBy(..) -> Block
    Released -> Release
  }
  transition(current.status, Worker, event, facts(current))
  |> result.map(MoveTo)
}

/// `claim_no` is the attempt that the owner saw, and `answered` is the answer
/// that this attempt already has. The same answer again is a repeat, whatever
/// happened since. Else only the newest attempt takes an answer, so that a
/// delayed call never acts on a newer one.
pub fn answer_attempt(
  current: Current,
  claim_no: Int,
  answered: Option(Answer),
  answer: Answer,
) -> Result(Move, Refusal) {
  use <- bool.guard(when: answered == Some(answer), return: Ok(Unchanged))
  use <- bool.guard(
    when: current.claim_no != claim_no,
    return: Error(StaleClaim),
  )
  let event = case answer {
    Unblocked -> Unblock
    Accepted -> Accept
    SentBack -> SendBack
  }
  transition(current.status, Owner, event, facts(current))
  |> result.map(MoveTo)
}

/// A cancelled task is a repeat; one that is done is refused.
pub fn cancel(current: Current) -> Result(Move, Refusal) {
  use <- bool.guard(when: current.status == Cancelled, return: Ok(Unchanged))
  transition(current.status, Owner, Cancel, facts(current))
  |> result.map(MoveTo)
}

/// Links change what a task waits for only before it starts.
pub fn check_links_may_change(status: Status) -> Result(Nil, Refusal) {
  case status {
    Todo | Ready -> Ok(Nil)
    Running | Blocked | Review | Done | Cancelled -> Error(NotAllowed)
  }
}

/// The move that the parents of a task ask for, if any.
pub fn follow_parents(current: Current) -> Move {
  let event = case current.parents {
    SomeUnfinished -> ParentAdded
    AllDone -> ParentsFinished
  }
  case transition(current.status, System, event, facts(current)) {
    Ok(status) -> MoveTo(status)
    Error(_) -> Unchanged
  }
}

/// The values that the task already has are a repeat. Else the caller has to have
/// seen the newest assignment, so that a late retry never undoes a newer change,
/// and only a task that has not started changes who it is for.
pub fn assign(
  current: Current,
  assignee: Option(String),
  assignment_no: Int,
  wanted: Assignment,
) -> Result(Step, Refusal) {
  let same =
    assignee == wanted.assignee && current.acceptance == wanted.acceptance
  use <- bool.guard(when: same, return: Ok(AlreadyDone))
  use <- bool.guard(
    when: assignment_no != wanted.seen,
    return: Error(NotAllowed),
  )
  case current.status {
    Todo | Ready -> Ok(Apply)
    Running | Blocked | Review | Done | Cancelled -> Error(NotAllowed)
  }
}

/// A claim names the assignee it saw, so that it never takes a task that was
/// given to somebody else meanwhile.
pub fn check_assignee_seen(
  assignee: Option(String),
  seen: Option(String),
) -> Result(Nil, Refusal) {
  case assignee == seen {
    True -> Ok(Nil)
    False -> Error(NotAllowed)
  }
}

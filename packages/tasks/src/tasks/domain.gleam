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

import gleam/bool
import gleam/list
import gleam/option.{type Option, Some}
import gleam/result
import gleam/string

/// One day.
const max_ttl_seconds = 86_400

const id_limit = 128

const id_characters =
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.:/"

pub type Status {
  Todo
  Ready
  Running
  Blocked
  Review
  Done
  Cancelled
}

pub type Actor {
  Owner
  Worker
  System
}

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
  Facts(unfinished_parents: Bool, review_required: Bool)
}

pub type BlockReason {
  NeedsInput
  NoAccess
  Transient
}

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

/// `parents` are sorted and unique, see `new_task`.
pub type NewTask {
  NewTask(
    board_id: String,
    task_id: String,
    title: String,
    body: String,
    review_required: Bool,
    parents: List(String),
  )
}

pub type Task {
  Task(
    task_id: String,
    title: String,
    body: String,
    review_required: Bool,
    status: Status,
    claim_no: Int,
    block: Option(#(BlockReason, String)),
    parents: List(String),
  )
}

pub type Link {
  Link(board_id: String, parent_id: String, child_id: String)
}

pub type LinkChange {
  Add
  Remove
}

pub type ClaimRequest {
  ClaimRequest(
    board_id: String,
    task_id: String,
    worker_id: String,
    claim_key: String,
    ttl_seconds: Int,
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

/// The task row, read after it was locked. `lease_expired` compares the end of
/// the lease with the clock of the database at that moment.
pub type Current {
  Current(
    status: Status,
    claim_no: Int,
    lease_expired: Bool,
    unfinished_parents: Bool,
    review_required: Bool,
  )
}

/// Write the new status, or it was written before.
pub type Move {
  MoveTo(Status)
  Unchanged
}

pub fn transition(
  status: Status,
  actor: Actor,
  event: Event,
  facts: Facts,
) -> Result(Status, Refusal) {
  let waiting = case facts.unfinished_parents {
    True -> Todo
    False -> Ready
  }
  let finished = case facts.review_required {
    True -> Review
    False -> Done
  }
  let move = fn(allowed: Bool, to: Status) -> Result(Status, Refusal) {
    bool.guard(when: allowed, return: Ok(to), otherwise: fn() {
      Error(NotAllowed)
    })
  }
  let by = fn(who: Actor, from: Status) { actor == who && status == from }
  case event {
    ParentsFinished ->
      move(by(System, Todo) && !facts.unfinished_parents, Ready)
    ParentAdded -> move(by(System, Ready) && facts.unfinished_parents, Todo)
    LeaseExpired -> move(by(System, Running), Ready)
    Claim -> move(by(Worker, Ready), Running)
    Release -> move(by(Worker, Running), Ready)
    Block -> move(by(Worker, Running), Blocked)
    Finish -> move(by(Worker, Running), finished)
    Unblock -> move(by(Owner, Blocked), waiting)
    Accept -> move(by(Owner, Review), Done)
    SendBack -> move(by(Owner, Review), waiting)
    Cancel -> {
      let open = [Todo, Ready, Running, Blocked, Review]
      move(actor == Owner && list.contains(open, status), Cancelled)
    }
  }
}

pub fn facts(current: Current) -> Facts {
  Facts(
    unfinished_parents: current.unfinished_parents,
    review_required: current.review_required,
  )
}

/// The claim holds the task: it is the newest, running and within its lease.
pub fn check_live(current: Current, claim_no: Int) -> Result(Nil, Refusal) {
  case
    current.status == Running
    && current.claim_no == claim_no
    && !current.lease_expired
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
  let event = case current.unfinished_parents {
    True -> ParentAdded
    False -> ParentsFinished
  }
  case transition(current.status, System, event, facts(current)) {
    Ok(status) -> MoveTo(status)
    Error(_) -> Unchanged
  }
}

/// An identifier is 1..128 characters from `A-Za-z0-9-_.:/`.
pub fn check_identifier(value: String, field: String) -> Result(Nil, Refusal) {
  let characters = string.to_graphemes(value)
  let length = list.length(characters)
  let known = list.all(characters, string.contains(id_characters, _))
  case length > 0 && length <= id_limit && known {
    True -> Ok(Nil)
    False -> Error(Invalid(field:))
  }
}

/// PostgreSQL cannot store the zero character in a text.
fn check_text(value: String, field: String) -> Result(Nil, Refusal) {
  case string.contains(value, "\u{0000}") {
    True -> Error(Invalid(field:))
    False -> Ok(Nil)
  }
}

fn check_filled(value: String, field: String) -> Result(Nil, Refusal) {
  case value {
    "" -> Error(Invalid(field:))
    _ -> check_text(value, field)
  }
}

pub fn check_task(board_id: String, task_id: String) -> Result(Nil, Refusal) {
  use _ <- result.try(check_identifier(board_id, "board_id"))
  check_identifier(task_id, "task_id")
}

/// The body may be empty. Parents are sorted, so that the same parents in
/// another order are the same task.
pub fn check_new_task(task: NewTask) -> Result(NewTask, Refusal) {
  use _ <- result.try(check_task(task.board_id, task.task_id))
  use _ <- result.try(check_filled(task.title, "title"))
  use _ <- result.try(check_text(task.body, "body"))
  use _ <- result.try(
    list.try_each(task.parents, check_identifier(_, "parents")),
  )
  use <- bool.guard(
    when: list.contains(task.parents, task.task_id),
    return: Error(Cycle),
  )
  let parents = task.parents |> list.unique |> list.sort(string.compare)
  Ok(NewTask(..task, parents:))
}

pub fn check_link(link: Link) -> Result(Nil, Refusal) {
  use _ <- result.try(check_identifier(link.board_id, "board_id"))
  use _ <- result.try(check_identifier(link.parent_id, "parent_id"))
  use _ <- result.try(check_identifier(link.child_id, "child_id"))
  case link.parent_id == link.child_id {
    True -> Error(Cycle)
    False -> Ok(Nil)
  }
}

pub fn check_attempt(attempt: Attempt) -> Result(Nil, Refusal) {
  check_task(attempt.board_id, attempt.task_id)
}

pub fn check_ttl(ttl_seconds: Int) -> Result(Nil, Refusal) {
  case ttl_seconds >= 1 && ttl_seconds <= max_ttl_seconds {
    True -> Ok(Nil)
    False -> Error(Invalid(field: "ttl_seconds"))
  }
}

pub fn check_claim(request: ClaimRequest) -> Result(Nil, Refusal) {
  use _ <- result.try(check_task(request.board_id, request.task_id))
  use _ <- result.try(check_identifier(request.worker_id, "worker_id"))
  use _ <- result.try(check_identifier(request.claim_key, "claim_key"))
  check_ttl(request.ttl_seconds)
}

pub fn check_ending(ending: Ending) -> Result(Nil, Refusal) {
  case ending {
    BlockedBy(note:, ..) -> check_filled(note, "note")
    Finished | Released -> Ok(Nil)
  }
}

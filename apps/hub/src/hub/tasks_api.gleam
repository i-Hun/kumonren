//// The task board of the personal agent: the route of its `tasks` tool, and the
//// same board for the person who owns it.
////
//// The hub picks the board from the owner of the session, so neither the engine
//// nor a person names one.
////
//// Every action is safe to send again with the same idempotency key. An action
//// of several steps reads the board first and does only what is left.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/dynamic/decode
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/access
import hub/context.{type Context}
import hub/reply
import hub/task_answer.{
  type Answer, type Problem, All, AlreadyRunning, One, Refused, UnfinishedParts,
}
import hub/turn_access
import identity
import people.{type Person}
import task_assignments
import tasks
import wisp.{type Request, type Response}

/// One request of the engine for the board of its person.
type Call {
  Call(context: Context, grant: identity.Grant, key: String, board_id: String)
}

type Wanted {
  Wanted(
    action: String,
    task: Option(String),
    title: String,
    body: String,
    part_of: Option(String),
  )
}

/// The route of the `tasks` tool. An agent of a team has no board and is
/// refused.
pub fn call(request: Request, context: Context, turn_id: String) -> Response {
  use _ <- turn_access.require_turn(request, context, turn_id)
  use key <- turn_access.require_key(request)
  use body <- wisp.require_json(request)
  use grant <- turn_access.require_running(request, context, turn_id)
  case decode.run(body, decoder()) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(wanted) -> {
      let refused = fn() { turn_access.tool_refused(context, grant) }
      // An agent that people wrote cannot name the board.
      use <- bool.lazy_guard(grant.written_agent != None, fn() {
        refused()
        reply.problem("tool_denied", 403)
      })
      use owner <- require_own_agent(context, grant.session_id, refused)
      Call(context:, grant:, key:, board_id: board_of(owner))
      |> act(wanted)
      |> task_answer.respond
    }
  }
}

/// The board of a signed-in person.
pub fn board(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  tasks.list(context.tasks, board_id: board_of(person.id))
  |> result.map(All)
  |> result.map_error(Refused)
  |> task_answer.respond
}

fn board_of(person_id: String) -> String {
  "person/" <> person_id
}

fn decoder() -> decode.Decoder(Wanted) {
  let text = fn(name, next) {
    decode.optional_field(name, None, decode.optional(decode.string), next)
  }
  use action <- decode.field("action", decode.string)
  use task <- text("task")
  use title <- text("title")
  use body <- text("body")
  use part_of <- text("part_of")
  decode.success(Wanted(
    action:,
    task:,
    title: option.unwrap(title, ""),
    body: option.unwrap(body, ""),
    part_of:,
  ))
}

fn act(call: Call, wanted: Wanted) -> Result(Answer, Problem) {
  case wanted.action {
    "list" ->
      tasks.list(call.context.tasks, board_id: call.board_id)
      |> task_answer.refusable
      |> result.map(All)
    "add" -> add(call, wanted) |> result.map(One)
    "start" -> named(wanted, start(call, _))
    "done" -> named(wanted, done(call, _))
    "drop" -> named(wanted, drop(call, _))
    _ -> Error(Refused(tasks.Invalid("action")))
  }
}

/// Runs an action on the task that the call names.
fn named(
  wanted: Wanted,
  run: fn(String) -> Result(tasks.Task, Problem),
) -> Result(Answer, Problem) {
  case wanted.task {
    None -> Error(Refused(tasks.Invalid("task")))
    Some(id) ->
      run(id) |> result.map(One) |> result.map_error(task_answer.field("task"))
  }
}

fn get(call: Call, task_id: String) -> Result(tasks.Task, Problem) {
  tasks.get(call.context.tasks, board_id: call.board_id, task_id:)
  |> task_answer.refusable
}

/// The same call of the same turn gives the same id, on any hub.
fn derived(call: Call, prefix: String, parts: List(String)) -> String {
  let text = string.join([call.grant.turn_id, call.key, ..parts], "\n")
  prefix
  <> "-"
  <> string.lowercase(
    bit_array.base16_encode(crypto.hash(crypto.Sha256, <<text:utf8>>)),
  )
}

fn add(call: Call, wanted: Wanted) -> Result(tasks.Task, Problem) {
  // Another whole is another request: it must not share the part.
  let id = derived(call, "task", [option.unwrap(wanted.part_of, "")])
  let create = fn() {
    tasks.create(
      call.context.tasks,
      board_id: call.board_id,
      task_id: id,
      title: wanted.title,
      body: wanted.body,
      acceptance: task_assignments.no_review,
      parents: [],
      assignee: None,
    )
    |> task_answer.refusable
    |> result.try(fn(_) { get(call, id) })
  }
  case wanted.part_of {
    None -> create()
    Some(whole_id) -> add_part(call, id, whole_id, create)
  }
}

/// A part is a parent of its whole: the whole waits for it. The steps are
/// create, release a running whole and link; a repeat does those that are left.
fn add_part(
  call: Call,
  id: String,
  whole_id: String,
  create: fn() -> Result(tasks.Task, Problem),
) -> Result(tasks.Task, Problem) {
  use whole <- result.try(
    get(call, whole_id) |> result.map_error(task_answer.field("part_of")),
  )
  use <- bool.lazy_guard(list.contains(whole.parents, id), create)
  // A part that was dropped or done must not be linked again by a repeat.
  case get(call, id) {
    Ok(tasks.Task(status: tasks.Done, ..))
    | Ok(tasks.Task(status: tasks.Cancelled, ..)) -> create()
    Ok(tasks.Task(status: tasks.Todo, ..))
    | Ok(tasks.Task(status: tasks.Ready, ..))
    | Ok(tasks.Task(status: tasks.Running, ..))
    | Ok(tasks.Task(status: tasks.Blocked, ..))
    | Ok(tasks.Task(status: tasks.Review, ..))
    | Error(Refused(tasks.UnknownTask)) -> {
      use _ <- result.try(case whole.status {
        tasks.Todo | tasks.Ready | tasks.Running -> Ok(Nil)
        tasks.Blocked | tasks.Review | tasks.Done | tasks.Cancelled ->
          Error(Refused(tasks.NotAllowed))
      })
      use _ <- result.try(create())
      use _ <- result.try(case whole.status {
        tasks.Running -> release(call, whole)
        tasks.Todo
        | tasks.Ready
        | tasks.Blocked
        | tasks.Review
        | tasks.Done
        | tasks.Cancelled -> Ok(Nil)
      })
      use _ <- result.try(
        tasks.link(
          call.context.tasks,
          board_id: call.board_id,
          parent_id: id,
          child_id: whole_id,
        )
        |> task_answer.refusable,
      )
      get(call, id)
    }
    Error(Refused(tasks.Invalid(_)) as problem)
    | Error(Refused(tasks.IdReused) as problem)
    | Error(Refused(tasks.NotAllowed) as problem)
    | Error(Refused(tasks.Cycle) as problem)
    | Error(Refused(tasks.StaleClaim) as problem)
    | Error(Refused(tasks.ClaimKeyReused) as problem)
    | Error(Refused(tasks.TryAgain) as problem)
    | Error(Refused(tasks.Failed(_)) as problem)
    | Error(UnfinishedParts as problem)
    | Error(AlreadyRunning as problem) -> Error(problem)
  }
}

fn claim(
  call: Call,
  task_id: String,
  claim_key: String,
) -> Result(tasks.Lease, Problem) {
  tasks.claim(
    call.context.tasks,
    board_id: call.board_id,
    task_id:,
    worker_id: "session/" <> call.grant.session_id,
    claim_key:,
    ttl_seconds: call.context.turn_seconds,
    assignee: None,
  )
  |> task_answer.refusable
}

/// Claims a ready or expired task. The key names the attempt before it.
fn reclaim(call: Call, task: tasks.Task) -> Result(tasks.Lease, Problem) {
  let key = derived(call, "claim", [int.to_string(task.claim_no)])
  claim(call, task.task_id, key)
}

fn release(call: Call, task: tasks.Task) -> Result(Nil, Problem) {
  let release = fn(claim_no) {
    tasks.release(
      call.context.tasks,
      board_id: call.board_id,
      task_id: task.task_id,
      claim_no:,
    )
  }
  use <- unless_stale(release(task.claim_no))
  use lease <- result.try(reclaim(call, task))
  release(lease.claim_no) |> task_answer.refusable |> result.replace(Nil)
}

/// Only a live claim can release or finish: `again` makes a new one when the
/// lease of this one expired.
fn unless_stale(
  ended: Result(tasks.Outcome, tasks.Refusal),
  again: fn() -> Result(Nil, Problem),
) -> Result(Nil, Problem) {
  case ended {
    Ok(_) -> Ok(Nil)
    Error(refusal) ->
      case refusal {
        tasks.StaleClaim -> again()
        tasks.Invalid(_)
        | tasks.UnknownTask
        | tasks.IdReused
        | tasks.NotAllowed
        | tasks.Cycle
        | tasks.ClaimKeyReused
        | tasks.TryAgain
        | tasks.Failed(_) -> Error(Refused(refusal))
      }
  }
}

fn start(call: Call, task_id: String) -> Result(tasks.Task, Problem) {
  let key = derived(call, "claim", ["start"])
  case claim(call, task_id, key) {
    Ok(_) -> get(call, task_id)
    // The module does not say who holds a task, not even to that session.
    Error(Refused(tasks.NotAllowed)) -> {
      use task <- result.try(get(call, task_id))
      Error(case task.status {
        tasks.Running -> AlreadyRunning
        tasks.Todo
        | tasks.Ready
        | tasks.Blocked
        | tasks.Review
        | tasks.Done
        | tasks.Cancelled -> Refused(tasks.NotAllowed)
      })
    }
    Error(Refused(tasks.Invalid(_)) as problem)
    | Error(Refused(tasks.UnknownTask) as problem)
    | Error(Refused(tasks.IdReused) as problem)
    | Error(Refused(tasks.Cycle) as problem)
    | Error(Refused(tasks.StaleClaim) as problem)
    | Error(Refused(tasks.ClaimKeyReused) as problem)
    | Error(Refused(tasks.TryAgain) as problem)
    | Error(Refused(tasks.Failed(_)) as problem)
    | Error(UnfinishedParts as problem)
    | Error(AlreadyRunning as problem) -> Error(problem)
  }
}

fn done(call: Call, task_id: String) -> Result(tasks.Task, Problem) {
  use task <- result.try(get(call, task_id))
  let finish = fn(claim_no) {
    tasks.finish(
      call.context.tasks,
      board_id: call.board_id,
      task_id:,
      claim_no:,
      result: None,
    )
  }
  let claim_and_finish = fn() {
    use lease <- result.try(reclaim(call, task))
    finish(lease.claim_no) |> task_answer.refusable |> result.replace(Nil)
  }
  use _ <- result.try(case task.status {
    tasks.Done -> Ok(Nil)
    tasks.Todo -> Error(UnfinishedParts)
    tasks.Ready -> claim_and_finish()
    tasks.Running -> unless_stale(finish(task.claim_no), claim_and_finish)
    tasks.Blocked | tasks.Review | tasks.Cancelled ->
      Error(Refused(tasks.NotAllowed))
  })
  get(call, task_id)
}

/// A cancelled parent is never done and would hold its whole for ever, so the
/// task is unlinked first.
fn drop(call: Call, task_id: String) -> Result(tasks.Task, Problem) {
  use task <- result.try(get(call, task_id))
  use <- bool.guard(
    when: task.status == tasks.Done,
    return: Error(Refused(tasks.NotAllowed)),
  )
  use waiting <- result.try(
    tasks.waiting_for(call.context.tasks, board_id: call.board_id, task_id:)
    |> task_answer.refusable,
  )
  use _ <- result.try(
    list.try_each(waiting, fn(child_id) {
      tasks.unlink(
        call.context.tasks,
        board_id: call.board_id,
        parent_id: task_id,
        child_id:,
      )
      |> task_answer.refusable
    }),
  )
  use _ <- result.try(
    tasks.cancel(call.context.tasks, board_id: call.board_id, task_id:)
    |> task_answer.refusable,
  )
  get(call, task_id)
}

/// For what belongs to the person's own agent, as their board: a turn of a team
/// agent may neither read nor change it. `next` gets the owner.
fn require_own_agent(
  context: Context,
  session_id: String,
  refused: fn() -> Nil,
  next: fn(String) -> Response,
) -> Response {
  case access.team(context, session_id), access.owner_of(context, session_id) {
    Ok(Some(_)), _ -> {
      refused()
      reply.problem("tool_denied", 403)
    }
    Ok(None), Ok(owner) -> next(owner)
    _, _ -> reply.problem("try_again", 503)
  }
}

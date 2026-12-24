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
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/access
import hub/context.{type Context}
import hub/reply
import hub/turn_access.{require_key, require_running, require_turn}
import identity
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

type Problem {
  Refused(tasks.Refusal)
  /// The task waits for parts that are not done.
  UnfinishedParts
  /// A start of a task that runs: it is continued without one.
  AlreadyRunning
}

type Answer {
  One(tasks.Task)
  All(List(tasks.Task))
}

pub fn call(request: Request, context: Context, turn_id: String) -> Response {
  use _ <- require_turn(request, context, turn_id)
  use key <- require_key(request)
  use body <- wisp.require_json(request)
  use grant <- require_running(request, context, turn_id)
  case decode.run(body, decoder()) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(wanted) -> {
      let refused = fn() { turn_access.tool_refused(context, grant) }
      use owner <- access.require_own_agent(context, grant.session_id, refused)
      Call(context:, grant:, key:, board_id: board_of(owner))
      |> act(wanted)
      |> respond
    }
  }
}

/// The board of a signed-in person.
pub fn board(context: Context, person_id: String) -> Response {
  tasks.list(context.tasks, board_id: board_of(person_id))
  |> result.map(All)
  |> result.map_error(Refused)
  |> respond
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
      |> refusable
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
    Some(id) -> run(id) |> result.map(One) |> result.map_error(field("task"))
  }
}

/// Names the field of the request that holds the refused task id.
fn field(name: String) -> fn(Problem) -> Problem {
  fn(problem) {
    case problem {
      Refused(tasks.Invalid("task_id")) -> Refused(tasks.Invalid(name))
      other -> other
    }
  }
}

fn refusable(result: Result(a, tasks.Refusal)) -> Result(a, Problem) {
  result.map_error(result, Refused)
}

fn get(call: Call, task_id: String) -> Result(tasks.Task, Problem) {
  tasks.get(call.context.tasks, board_id: call.board_id, task_id:)
  |> refusable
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
      review_required: False,
      parents: [],
    )
    |> refusable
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
    get(call, whole_id) |> result.map_error(field("part_of")),
  )
  use <- bool.lazy_guard(list.contains(whole.parents, id), create)
  // A part that was dropped or done must not be linked again by a repeat.
  case get(call, id) {
    Ok(tasks.Task(status: tasks.Done, ..))
    | Ok(tasks.Task(status: tasks.Cancelled, ..)) -> create()
    Ok(_) | Error(Refused(tasks.UnknownTask)) -> {
      use _ <- result.try(case whole.status {
        tasks.Todo | tasks.Ready | tasks.Running -> Ok(Nil)
        tasks.Blocked | tasks.Review | tasks.Done | tasks.Cancelled ->
          Error(Refused(tasks.NotAllowed))
      })
      use _ <- result.try(create())
      use _ <- result.try(case whole.status {
        tasks.Running -> release(call, whole)
        _ -> Ok(Nil)
      })
      use _ <- result.try(
        tasks.link(
          call.context.tasks,
          board_id: call.board_id,
          parent_id: id,
          child_id: whole_id,
        )
        |> refusable,
      )
      get(call, id)
    }
    Error(problem) -> Error(problem)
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
  )
  |> refusable
}

/// A new claim of a ready task or of one whose lease expired. The key names the
/// attempt before it, so a repeat after a later expiry claims again.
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
  case release(task.claim_no) {
    // Its lease expired: only a live claim can release.
    Error(tasks.StaleClaim) -> {
      use lease <- result.try(reclaim(call, task))
      release(lease.claim_no) |> refusable |> result.replace(Nil)
    }
    other -> other |> refusable |> result.replace(Nil)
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
        _ -> Refused(tasks.NotAllowed)
      })
    }
    Error(problem) -> Error(problem)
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
    )
  }
  let claim_and_finish = fn() {
    use lease <- result.try(reclaim(call, task))
    finish(lease.claim_no) |> refusable |> result.replace(Nil)
  }
  use _ <- result.try(case task.status {
    tasks.Done -> Ok(Nil)
    tasks.Todo -> Error(UnfinishedParts)
    tasks.Ready -> claim_and_finish()
    tasks.Running ->
      case finish(task.claim_no) {
        Error(tasks.StaleClaim) -> claim_and_finish()
        other -> other |> refusable |> result.replace(Nil)
      }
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
    |> refusable,
  )
  use _ <- result.try(
    list.try_each(waiting, fn(child_id) {
      tasks.unlink(
        call.context.tasks,
        board_id: call.board_id,
        parent_id: task_id,
        child_id:,
      )
      |> refusable
    }),
  )
  use _ <- result.try(
    tasks.cancel(call.context.tasks, board_id: call.board_id, task_id:)
    |> refusable,
  )
  get(call, task_id)
}

fn respond(answer: Result(Answer, Problem)) -> Response {
  case answer {
    Ok(One(task)) -> reply.ok([#("task", view(task, with_body: True))], 200)
    Ok(All(found)) -> reply.ok([#("tasks", json.array(found, listed))], 200)
    Error(UnfinishedParts) -> reply.problem("unfinished_parts", 409)
    Error(AlreadyRunning) -> reply.problem("already_running", 409)
    Error(Refused(refusal)) -> refused(refusal)
  }
}

fn refused(refusal: tasks.Refusal) -> Response {
  case refusal {
    tasks.Invalid(field:) -> reply.problem("invalid_" <> field, 422)
    tasks.UnknownTask -> reply.problem("unknown_task", 404)
    tasks.IdReused | tasks.ClaimKeyReused ->
      reply.problem("idempotency_key_reused", 409)
    tasks.NotAllowed -> reply.problem("not_allowed", 409)
    tasks.Cycle -> reply.problem("cycle", 409)
    tasks.StaleClaim -> reply.problem("stale_claim", 409)
    tasks.TryAgain -> reply.problem("try_again", 503)
    tasks.Failed(detail:) -> reply.defect("tasks: " <> detail)
  }
}

/// A closed task in a list is only a line.
fn listed(task: tasks.Task) -> Json {
  let closed = task.status == tasks.Done || task.status == tasks.Cancelled
  view(task, with_body: !closed)
}

fn view(task: tasks.Task, with_body with_body: Bool) -> Json {
  let body = case with_body {
    True -> [#("body", json.string(task.body))]
    False -> []
  }
  json.object(
    list.flatten([
      [
        #("id", json.string(task.task_id)),
        #("title", json.string(task.title)),
      ],
      body,
      [
        #("status", json.string(status(task.status))),
        #("parts", json.array(task.parents, json.string)),
      ],
    ]),
  )
}

fn status(status: tasks.Status) -> String {
  case status {
    tasks.Todo -> "todo"
    tasks.Ready -> "ready"
    tasks.Running -> "running"
    tasks.Blocked -> "blocked"
    tasks.Review -> "review"
    tasks.Done -> "done"
    tasks.Cancelled -> "cancelled"
  }
}

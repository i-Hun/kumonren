//// The task board of a team, for its current members. Anybody else gets the
//// answer for a team that is not there.
////
//// The agent has no route to this board. `team_board/settle` brings a task whose turn
//// is done to review, where a person accepts it, or with full autonomy to its end.

import audit
import gleam/bool
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/access
import hub/context.{type Context}
import hub/reply
import hub/task_answer
import hub/team_board/action
import hub/team_board/plan_body
import hub/team_board/settle
import hub/team_board/shared.{type Board, type Problem}
import hub/team_board/view
import hub/turn_access
import people.{type Person}
import rights
import task_goals
import tasks
import wisp.{type Request, type Response}

pub fn list(context: Context, person: Person, team: String) -> Response {
  use <- access.require_member(context, person, team)
  let board = shared.new(context, team, audit.Person(person.id))
  let found = {
    use before <- result.try(all(board))
    list.each(before, settle.task(context, team, _))
    all(board)
  }
  case found {
    Ok(found) -> reply.ok([#("tasks", json.array(found, view.listed))], 200)
    Error(problem) -> refused(problem)
  }
}

fn all(board: Board) -> Result(List(tasks.Task), Problem) {
  tasks.list(board.store, board_id: shared.id(board)) |> shared.refusable
}

type New {
  New(
    title: String,
    body: String,
    assignee: Option(String),
    waits_for: List(String),
    plan: Option(Option(task_goals.Goal)),
  )
}

fn new_task() -> decode.Decoder(New) {
  use title <- decode.field("title", decode.string)
  use body <- decode.optional_field("body", "", decode.string)
  use assignee <- decode.optional_field(
    "assignee",
    None,
    decode.optional(decode.string),
  )
  use waits_for <- decode.optional_field(
    "waits_for",
    [],
    decode.list(decode.string),
  )
  use plan <- plan_body.field()
  decode.success(New(title:, body:, assignee:, waits_for:, plan:))
}

pub fn create(
  request: Request,
  context: Context,
  person: Person,
  team: String,
) -> Response {
  use <- access.require_member(context, person, team)
  use key <- turn_access.require_key(request)
  use body <- wisp.require_json(request)
  case decode.run(body, new_task()) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(wanted) -> {
      let board = shared.new(context, team, audit.Person(person.id))
      let task_id = "task-" <> shared.digest([team, person.id, key])
      case add(board, task_id, wanted) {
        Ok(repeat) -> changed(board, task_id, repeat)
        Error(problem) -> refused(problem)
      }
    }
  }
}

/// A repeat finds its task also when the assignee has left the team or was
/// changed since.
fn add(
  board: Board,
  task_id: String,
  wanted: New,
) -> Result(tasks.Outcome, Problem) {
  use <- bool.guard(
    string.trim(wanted.title) == "",
    Error(shared.Refused(tasks.Invalid("title"))),
  )
  use _ <- result.try(case wanted.plan {
    None -> Ok(Nil)
    Some(goal) -> {
      use <- bool.guard(
        wanted.assignee != Some(shared.agent),
        Error(shared.Refused(tasks.Invalid("plan"))),
      )
      case goal {
        Some(goal) -> task_goals.check_goal(goal) |> shared.refusable
        None -> Ok(Nil)
      }
    }
  })
  use _ <- result.try(case shared.get(board, task_id) {
    Ok(_) -> Ok(Nil)
    Error(problem) ->
      case problem == shared.Refused(tasks.UnknownTask) {
        False -> Error(problem)
        True -> action.check_assignee(board, wanted.assignee)
      }
  })
  tasks.create(
    board.store,
    board_id: shared.id(board),
    task_id:,
    title: wanted.title,
    body: wanted.body,
    acceptance: shared.acceptance(board, wanted.assignee),
    parents: wanted.waits_for,
    assignee: wanted.assignee,
  )
  |> shared.refusable
  |> result.try(fn(outcome) {
    plan_new(board, task_id, wanted.plan, outcome) |> result.replace(outcome)
  })
}

/// A repeat writes the plan only if the first call did not, and only while the
/// card has not started.
fn plan_new(
  board: Board,
  task_id: String,
  plan: Option(Option(task_goals.Goal)),
  outcome: tasks.Outcome,
) -> Result(Nil, Problem) {
  let goals = shared.goals(board.context)
  case plan {
    Some(Some(goal)) -> {
      use now <- result.try(task_goals.plan(goals, task_id) |> shared.refusable)
      use <- bool.guard(outcome == tasks.Repeated && now.goal != None, Ok(Nil))
      case task_goals.set_goal(goals, task_id, Some(goal)) {
        Error(tasks.NotAllowed) if outcome == tasks.Repeated -> Ok(Nil)
        Ok(Nil) -> Ok(Nil)
        Error(tasks.NotAllowed as refusal)
        | Error(tasks.Invalid(..) as refusal)
        | Error(tasks.UnknownTask as refusal)
        | Error(tasks.IdReused as refusal)
        | Error(tasks.Cycle as refusal)
        | Error(tasks.StaleClaim as refusal)
        | Error(tasks.ClaimKeyReused as refusal)
        | Error(tasks.TryAgain as refusal)
        | Error(tasks.Failed(..) as refusal) -> Error(shared.Refused(refusal))
      }
    }
    Some(None) | None -> Ok(Nil)
  }
}

fn changed(board: Board, task_id: String, outcome: tasks.Outcome) -> Response {
  let effect = case outcome {
    tasks.Applied -> reply.Applied
    tasks.Repeated -> reply.Replayed
  }
  case shared.get(board, task_id) {
    Ok(task) ->
      reply.ok([#("task", view.full(task)), reply.replayed(effect)], 200)
    Error(problem) -> refused(problem)
  }
}

pub fn read(
  context: Context,
  person: Person,
  team: String,
  task_id: String,
) -> Response {
  use <- access.require_member(context, person, team)
  let board = shared.new(context, team, audit.Person(person.id))
  case shown(board, task_id) {
    Ok(fields) -> reply.ok(fields, 200)
    Error(problem) -> refused(problem)
  }
}

fn shown(
  board: Board,
  task_id: String,
) -> Result(List(#(String, json.Json)), Problem) {
  use before <- result.try(shared.get(board, task_id))
  settle.task(board.context, board.team, before)
  use task <- result.try(shared.get(board, task_id))
  use attempts <- result.try(shared.attempts(board, task_id))
  use run <- result.try(case shared.latest_run(attempts) {
    None -> Ok(None)
    Some(#(person, origin)) -> {
      use found <- result.map(shared.turn(board, person, origin, task_id))
      option.map(found, fn(found) {
        #(person, shared.conversation_name(origin, task_id), found.1)
      })
    }
  })
  use goal <- result.map(view.goal(board, task))
  [
    #("task", view.full(task)),
    #("attempts", json.array(attempts, view.attempt)),
    #("run", view.run(run)),
    ..goal
  ]
}

fn wanted() -> decode.Decoder(action.Wanted) {
  let text = fn(name, next) {
    decode.optional_field(name, None, decode.optional(decode.string), next)
  }
  let number = fn(name, next) {
    decode.optional_field(name, None, decode.optional(decode.int), next)
  }
  use action <- decode.field("action", decode.string)
  use revision <- number("revision")
  use assignment <- number("assignment")
  use assignee <- text("assignee")
  use result <- text("result")
  use note <- text("note")
  use waits_for <- decode.optional_field(
    "waits_for",
    [],
    decode.list(decode.string),
  )
  use plan <- plan_body.field()
  use start_at <- number("start_at")
  decode.success(action.Wanted(
    action:,
    revision:,
    assignee:,
    assignment:,
    result:,
    note:,
    waits_for:,
    plan:,
    start_at:,
  ))
}

pub fn act(
  request: Request,
  context: Context,
  person: Person,
  team: String,
  task_id: String,
) -> Response {
  use <- access.require_member(context, person, team)
  use _ <- turn_access.require_key(request)
  use body <- wisp.require_json(request)
  case decode.run(body, wanted()) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(wanted) -> {
      let board = shared.new(context, team, audit.Person(person.id))
      let done = {
        use before <- result.try(shared.get(board, task_id))
        settle.task(context, team, before)
        use task <- result.try(shared.get(board, task_id))
        action.run(board, person.id, task, wanted)
      }
      case done {
        Ok(repeat) -> changed(board, task_id, repeat)
        Error(problem) -> refused(problem)
      }
    }
  }
}

fn refused(problem: Problem) -> Response {
  case problem {
    shared.NotAssignee -> reply.problem("not_assignee", 403)
    shared.NoSandbox -> reply.problem("no_sandbox", 409)
    shared.ConversationUsed -> reply.problem("task_conversation_used", 409)
    shared.Turn(refusal) -> reply.refuse(refusal)
    shared.Members(refusal) ->
      case refusal == rights.TryAgain {
        True -> reply.problem("try_again", 503)
        False -> reply.defect("rights: " <> string.inspect(refusal))
      }
    shared.Refused(refusal) -> task_answer.refused(refusal)
  }
}

//// The task board of a team, for its current members. Anybody else gets the
//// answer for a team that is not there.
////
//// A person accepts what the agent did: the agent has no route to this board,
//// and `team_board/settle` only brings a task to review.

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
import hub/key_principal
import hub/reply
import hub/task_answer
import hub/team_board/action
import hub/team_board/settle
import hub/team_board/shared.{type Board, type Problem}
import hub/team_board/view
import hub/turn_access
import people.{type Person}
import rights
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
  decode.success(New(title:, body:, assignee:, waits_for:))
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
fn add(board: Board, task_id: String, wanted: New) -> Result(Bool, Problem) {
  use <- bool.guard(
    string.trim(wanted.title) == "",
    Error(shared.Refused(tasks.Invalid("title"))),
  )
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
    review_required: wanted.assignee == Some(shared.agent),
    parents: wanted.waits_for,
    assignee: wanted.assignee,
  )
  |> result.map(fn(outcome) { outcome == tasks.Repeated })
  |> shared.refusable
}

fn changed(board: Board, task_id: String, replayed: Bool) -> Response {
  case shared.get(board, task_id) {
    Ok(task) ->
      reply.ok(
        [#("task", view.full(task)), #("replayed", json.bool(replayed))],
        200,
      )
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
  use run <- result.map(case shared.latest_run(attempts) {
    None -> Ok(None)
    Some(#(person, origin)) -> {
      use found <- result.map(shared.turn(board, person, origin, task_id))
      option.map(found, fn(found) {
        #(person, shared.conversation_name(origin, task_id), found.1)
      })
    }
  })
  [
    #("task", view.full(task)),
    #("attempts", json.array(attempts, view.attempt)),
    #("run", view.run(run)),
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
  decode.success(action.Wanted(
    action:,
    revision:,
    assignee:,
    assignment:,
    result:,
    note:,
    waits_for:,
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
      let board = shared.Board(..board, key: key_principal.sender(person))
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

//// Shared board operations for the owner of a personal board or a team member.

import audit
import gleam/dict.{type Dict}
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/access
import hub/card_priority
import hub/ceiling
import hub/context.{type Context}
import hub/conversation_activity
import hub/plan_api
import hub/reply
import hub/task_answer
import hub/team_board/action
import hub/team_board/card_limit
import hub/team_board/card_request
import hub/team_board/creation
import hub/team_board/plan_body
import hub/team_board/refusal
import hub/team_board/settle
import hub/team_board/shared.{type Board, type Problem}
import hub/team_board/view
import hub/turn_access
import people.{type Person}
import sessions
import storage
import tasks
import wisp.{type Request, type Response}

pub fn list(context: Context, person: Person, team: String) -> Response {
  use <- access.require_member(context, person, team)
  list_on(shared.new(context, team, audit.Person(person.id)))
}

pub fn list_on(board: Board) -> Response {
  let found = {
    use before <- result.try(all(board))
    let turns =
      list.map(before, fn(task) {
        #(task.task_id, settle.on_board(board, task))
      })
    use waiting <- result.try(waiting_for_person(board.context, turns))
    use tasks <- result.try(all(board))
    use tasks <- result.map(card_limit.shown(board, tasks))
    #(tasks, waiting)
  }
  case found {
    Ok(#(found, waiting)) -> {
      let listed = fn(task: tasks.Task) {
        view.listed(board, task, asked(waiting, task.task_id))
      }
      let cards = #("tasks", json.array(found, listed))
      case board.owner {
        None -> reply.ok([cards], 200)
        Some(_) ->
          case plan_api.fields(board.context, shared.id(board)) {
            Ok(fields) -> reply.ok([cards, ..fields], 200)
            Error(refusal) -> task_answer.refused(refusal)
          }
      }
    }
    Error(problem) -> refusal.refused(problem)
  }
}

fn all(board: Board) -> Result(List(tasks.Task), Problem) {
  tasks.list_board(board.store, board_id: shared.id(board)) |> shared.refusable
}

/// By task id what the tasks whose turn waits for a person ask, of each task and
/// the turn that settling it read.
fn waiting_for_person(
  context: Context,
  turns: List(#(String, Option(sessions.Turn))),
) -> Result(Dict(String, conversation_activity.Ask), Problem) {
  let paused =
    list.filter_map(turns, fn(found) {
      case found.1 {
        Some(sessions.Turn(turn_id:, state:)) ->
          case state {
            sessions.Waiting -> Ok(#(found.0, turn_id))
            sessions.Running
            | sessions.Stopping
            | sessions.Stopped
            | sessions.Done(..)
            | sessions.Failed(..) -> Error(Nil)
          }
        None -> Error(Nil)
      }
    })
  use asking <- result.map(
    conversation_activity.asking(context, list.map(paused, fn(turn) { turn.1 }))
    |> result.map_error(fn(failure) {
      shared.Refused(case failure {
        storage.Unavailable -> tasks.TryAgain
        storage.Constraint(name:) -> tasks.Failed("constraint " <> name)
        storage.Defect(detail:) -> tasks.Failed(detail)
      })
    }),
  )
  list.filter_map(paused, fn(turn) {
    dict.get(asking, turn.1) |> result.map(fn(ask) { #(turn.0, ask) })
  })
  |> dict.from_list
}

fn asked(
  waiting: Dict(String, conversation_activity.Ask),
  task_id: String,
) -> Option(conversation_activity.Ask) {
  dict.get(waiting, task_id) |> option.from_result
}

pub fn plan(
  request: Request,
  context: Context,
  person: Person,
  team: String,
) -> Response {
  use <- access.require_member(context, person, team)
  use context <- ceiling.on_team(context, team)
  use key <- turn_access.require_key(request)
  use body <- wisp.require_json(request)
  case decode.run(body, card_request.plan()) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(#(model, cards)) ->
      case creation.batch(context, person.id, team, key, model, cards) {
        Error(problem) -> refusal.refused(problem)
        Ok(#(outcome, found)) ->
          reply.ok(
            [
              #("tasks", json.array(found, view.full)),
              #("replayed", json.bool(outcome == tasks.Repeated)),
            ],
            200,
          )
      }
  }
}

pub fn create(
  request: Request,
  context: Context,
  person: Person,
  team: String,
) -> Response {
  use <- access.require_member(context, person, team)
  use context <- ceiling.on_team(context, team)
  create_on(
    request,
    shared.new(context, team, audit.Person(person.id)),
    person.id,
  )
}

pub fn create_on(request: Request, board: Board, person: String) -> Response {
  use key <- turn_access.require_key(request)
  use body <- wisp.require_json(request)
  case decode.run(body, card_request.card()) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(wanted) -> {
      // Keep the original idempotency namespace of each route.
      let scope = case board.owner {
        None -> board.team
        Some(_) -> shared.id(board)
      }
      let task_id = "task-" <> shared.digest([scope, person, key])
      case creation.add(board, person, task_id, wanted) {
        Ok(repeat) -> changed(board, task_id, repeat)
        Error(problem) -> refusal.refused(problem)
      }
    }
  }
}

fn changed(board: Board, task_id: String, outcome: tasks.Outcome) -> Response {
  let effect = case outcome {
    tasks.Applied -> reply.Applied
    tasks.Repeated -> reply.Replayed
  }
  case shared.get(board, task_id) {
    Ok(task) ->
      reply.ok(
        [#("task", view.changed(board, task)), reply.replayed(effect)],
        200,
      )
    Error(problem) -> refusal.refused(problem)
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
  read_on(board, task_id, person.id)
}

pub fn read_on(board: Board, task_id: String, person: String) -> Response {
  case shown(board, task_id, person) {
    Ok(fields) -> reply.ok(fields, 200)
    Error(problem) -> refusal.refused(problem)
  }
}

fn shown(
  board: Board,
  task_id: String,
  person: String,
) -> Result(List(#(String, json.Json)), Problem) {
  use before <- result.try(shared.get(board, task_id))
  let settled = settle.on_board(board, before)
  use waiting <- result.try(
    waiting_for_person(board.context, [#(task_id, settled)]),
  )
  use task <- result.try(shared.get(board, task_id))
  use limited <- result.try(card_limit.shown(board, [task]))
  let task = list.first(limited) |> result.unwrap(task)
  use limits <- result.try(card_limit.fields(board, task_id))
  view.detail(board, task, person, asked(waiting, task_id))
  |> result.map(list.prepend(_, #("autonomy", limits)))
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
  use assignment <- decode.optional_field(
    "assignment",
    None,
    decode.map(decode.int, Some),
  )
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
  use model <- text("model")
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
    model:,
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
  use context <- ceiling.on_team(context, team)
  let board = shared.new(context, team, audit.Person(person.id))
  act_on(request, board, person.id, task_id)
}

pub fn act_on(
  request: Request,
  board: Board,
  person: String,
  task_id: String,
) -> Response {
  use key <- turn_access.require_key(request)
  use body <- wisp.require_json(request)
  case decode.run(body, card_priority.action()), decode.run(body, wanted()) {
    // A priority has a receipt of its own and never starts or settles work.
    Ok(word), _ ->
      case card_priority.change(board, person, task_id, key, word) {
        Ok(repeat) -> changed(board, task_id, repeat)
        Error(problem) -> refusal.refused(problem)
      }
    Error(_), Error(_) -> reply.problem("invalid_body", 422)
    Error(_), Ok(wanted) -> {
      // Guard both reads: settlement can change the card, and the assignment
      // may change while we settle it.
      let current = fn() {
        use task <- result.try(shared.get(board, task_id))
        let revision = Some(task.claim_no)
        case wanted.action, wanted.assignment {
          "plan", _ if board.owner != None ->
            Error(shared.Refused(tasks.Invalid("action")))
          "start", _ if board.owner != None && task.assignee != board.owner ->
            Error(shared.NotAssignee)
          "start", Some(seen) if seen != task.assignment_no ->
            Error(shared.Refused(tasks.NotAllowed))
          "start", _
          | "schedule", _
            if task.assignee == Some(shared.agent) && wanted.revision == revision
          ->
            case task.model {
              None -> Error(shared.Turn(sessions.ModelNotSelected))
              Some(_) if wanted.model != task.model -> Error(shared.ModelChanged)
              Some(_) -> Ok(task)
            }
          _, _ -> Ok(task)
        }
      }
      let done = {
        use before <- result.try(current())
        let _turn = settle.on_board(board, before)
        use task <- result.try(current())
        action.run(board, person, task, wanted)
      }
      case done {
        Ok(repeat) -> changed(board, task_id, repeat)
        Error(problem) -> refusal.refused(problem)
      }
    }
  }
}

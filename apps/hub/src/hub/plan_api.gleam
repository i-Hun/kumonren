//// The person's side of a plan: start it, discard it, or stop being asked.
//// The board is always that of the caller, never one a path names.

import gleam/dynamic/decode
import gleam/json.{type Json}
import gleam/list
import gleam/result
import hub/context.{type Context}
import hub/reply
import hub/task_answer
import hub/turn_access
import people.{type Person}
import task_plans
import tasks
import wisp.{type Request, type Response}

/// What the board of a person says about plans, beside its cards.
pub fn fields(
  context: Context,
  board: String,
) -> Result(List(#(String, Json)), tasks.Refusal) {
  use held <- result.try(task_plans.held(context.database, board))
  use ask <- result.map(task_plans.asks(context.database, board))
  let plan = fn(plan: task_plans.Held) {
    json.object([
      #("project", json.string(plan.project)),
      #("title", json.string(plan.title)),
      #("cards", json.array(plan.cards, json.string)),
    ])
  }
  [#("plans", json.array(held, plan)), #("ask_before_plan", json.bool(ask))]
}

fn board_of(person: Person) -> String {
  "person/" <> person.id
}

fn done(outcome: Result(Nil, tasks.Refusal)) -> Response {
  case outcome {
    Ok(Nil) -> reply.ok([], 200)
    Error(refusal) -> task_answer.refused(refusal)
  }
}

/// `start` lets the cards of a held plan run; `discard` cancels them.
pub fn act(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [project] -> {
      use _ <- turn_access.require_key(request)
      use body <- wisp.require_json(request)
      case decode.run(body, decode.at(["action"], decode.string)) {
        Ok("start") ->
          done(task_plans.start(context.database, board_of(person), project))
        Ok("discard") ->
          done(task_plans.discard(
            context.database,
            board_of(person),
            project,
            person.id,
          ))
        Ok(_) | Error(_) -> reply.problem("invalid_body", 422)
      }
    }
    _ -> wisp.not_found()
  }
}

pub fn configure(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case list.is_empty(values) {
    False -> wisp.not_found()
    True -> {
      use _ <- turn_access.require_key(request)
      use body <- wisp.require_json(request)
      case decode.run(body, decode.at(["ask"], decode.bool)) {
        Error(_) -> reply.problem("invalid_body", 422)
        Ok(ask) ->
          done(task_plans.set_asks(context.database, board_of(person), ask))
      }
    }
  }
}

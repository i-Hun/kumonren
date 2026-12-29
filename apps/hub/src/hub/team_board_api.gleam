//// A personal board always belongs to the caller, never to a path parameter.

import audit
import gleam/dynamic/decode
import hub/access
import hub/context.{type Context}
import hub/reply
import hub/task_answer
import hub/team_board
import hub/team_board/shared
import hub/turn_access
import people.{type Person}
import tasks
import wisp.{type Request, type Response}

fn personal(context: Context, person: Person) -> shared.Board {
  shared.personal(context, person.id, audit.Person(person.id))
}

pub fn list(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [] -> team_board.list_on(personal(context, person))
    [team] -> team_board.list(context, person, team)
    _ -> wisp.not_found()
  }
}

pub fn create(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [] -> team_board.create_on(request, personal(context, person), person.id)
    [team] -> team_board.create(request, context, person, team)
    _ -> wisp.not_found()
  }
}

pub fn plan(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [team] -> team_board.plan(request, context, person, team)
    _ -> wisp.not_found()
  }
}

pub fn read(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [task] -> team_board.read_on(personal(context, person), task, person.id)
    [team, task] -> team_board.read(context, person, team, task)
    _ -> wisp.not_found()
  }
}

fn move() -> decode.Decoder(#(String, String, String)) {
  use column <- decode.field("column", decode.string)
  use anchor <- decode.field("anchor", decode.string)
  use side <- decode.field("side", decode.string)
  decode.success(#(column, anchor, side))
}

/// Ordering never starts or settles work. A retry returns just the outcome
/// of this move, not the current state of a potentially changed task.
pub fn order(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [task] -> reorder(request, personal(context, person), person.id, task)
    [team, task] -> {
      use <- access.require_member(context, person, team)
      let board = shared.new(context, team, audit.Person(person.id))
      reorder(request, board, person.id, task)
    }
    _ -> wisp.not_found()
  }
}

fn reorder(
  request: Request,
  board: shared.Board,
  person: String,
  task_id: String,
) -> Response {
  use key <- turn_access.require_key(request)
  use body <- wisp.require_json(request)
  case decode.run(body, move()) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(#(column, anchor, side)) -> {
      let board_id = shared.id(board)
      let outcome =
        tasks.reorder(
          board.store,
          board_id:,
          task_id:,
          column:,
          anchor:,
          side:,
          request_key: shared.digest([board_id, person, key]),
        )
      case outcome {
        Ok(tasks.Applied) -> reply.ok([reply.replayed(reply.Applied)], 200)
        Ok(tasks.Repeated) -> reply.ok([reply.replayed(reply.Replayed)], 200)
        Error(refusal) -> task_answer.refused(refusal)
      }
    }
  }
}

pub fn act(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [task] ->
      team_board.act_on(request, personal(context, person), person.id, task)
    [team, task] -> team_board.act(request, context, person, team, task)
    _ -> wisp.not_found()
  }
}

//// The routes of the board of a team: the values of the path, handed to
//// `team_board`.

import hub/context.{type Context}
import hub/team_board
import people.{type Person}
import wisp.{type Request, type Response}

pub fn list(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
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
    [team] -> team_board.create(request, context, person, team)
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
    [team, task] -> team_board.read(context, person, team, task)
    _ -> wisp.not_found()
  }
}

pub fn act(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [team, task] -> team_board.act(request, context, person, team, task)
    _ -> wisp.not_found()
  }
}

//// The files of a card in the public API. A board of a team takes its members.

import audit
import files
import gleam/json
import gleam/list
import gleam/result
import hub/access
import hub/card_files
import hub/card_history
import hub/context.{type Context}
import hub/file_api
import hub/reply
import hub/team_board/refusal
import hub/team_board/shared.{type Board}
import people.{type Person}
import wisp.{type Request, type Response}

/// `values` are the team of a team board, the card, and then `more` values.
fn on_card(
  context: Context,
  person: Person,
  values: List(String),
  more: Int,
  next: fn(Board, String, List(String)) -> Response,
) -> Response {
  let found = fn(board, task_id, rest) {
    case shared.get(board, task_id) {
      Ok(_) -> next(board, task_id, rest)
      Error(problem) -> refusal.refused(problem)
    }
  }
  let actor = audit.Person(person.id)
  case list.length(values) - more, values {
    1, [task_id, ..rest] ->
      found(shared.personal(context, person.id, actor), task_id, rest)
    2, [team, task_id, ..rest] -> {
      use <- access.require_member(context, person, team)
      found(shared.new(context, team, actor), task_id, rest)
    }
    _, _ -> wisp.not_found()
  }
}

pub fn index(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use _, task_id, _ <- on_card(context, person, values, 0)
  case files.list(context.database, session_id: card_files.key(task_id)) {
    Error(refusal) -> file_api.refused(refusal)
    Ok(found) ->
      reply.ok(
        [
          #(
            "files",
            json.array(found, fn(file) { json.object(file_api.fields(file)) }),
          ),
        ],
        200,
      )
  }
}

pub fn upload(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use _, task_id, _ <- on_card(context, person, values, 0)
  let name =
    wisp.get_query(request) |> list.key_find("name") |> result.unwrap("")
  let request = wisp.set_max_body_size(request, files.byte_limit)
  use content <- wisp.require_bit_array_body(request)
  let kept =
    files.attach(
      context.database,
      context.bucket,
      session_id: card_files.key(task_id),
      person_id: person.id,
      name:,
      content:,
    )
  case kept {
    Ok(file) -> reply.ok(file_api.fields(file), 200)
    Error(refusal) -> file_api.refused(refusal)
  }
}

pub fn download(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use _, task_id, rest <- on_card(context, person, values, 1)
  case rest {
    [file_id] -> file_api.send(context, card_files.key(task_id), file_id)
    _ -> wisp.not_found()
  }
}

/// Takes a wrong or sensitive file off the card and out of its runs. The action
/// log keeps who did it, without the name of the file.
pub fn remove(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use board, task_id, rest <- on_card(context, person, values, 1)
  case rest {
    [file_id] -> {
      let key = card_files.key(task_id)
      case files.remove_card_file(context.database, card: key, file_id:) {
        Ok(True) -> {
          card_history.file_removed(board, task_id, person.id)
          wisp.no_content()
        }
        Ok(False) -> reply.problem("unknown_file", 404)
        Error(refusal) -> file_api.refused(refusal)
      }
    }
    _ -> wisp.not_found()
  }
}

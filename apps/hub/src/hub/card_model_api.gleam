//// Model settings belong to the signed-in person or the team in the path.
//// Changing a card, unlike changing a team default, is a member action.

import audit
import gleam/bool
import gleam/dynamic/decode
import gleam/json
import gleam/option.{type Option, None}
import gleam/result
import hub/access
import hub/attempt_history
import hub/card_model
import hub/context.{type Context}
import hub/record
import hub/reply
import hub/task_answer
import hub/task_thread_api
import hub/team_board/shared
import hub/turn_access
import people.{type Person}
import pog
import rights
import sessions
import storage
import task_models
import tasks
import wisp.{type Request, type Response}

pub fn scope(
  context: Context,
  person: Person,
  values: List(String),
  next: fn(String, Bool) -> Response,
) -> Response {
  case values {
    [] -> next("person/" <> person.id, True)
    [team] -> {
      use <- access.require_member(context, person, team)
      let board = "team/" <> team
      case
        rights.check(
          rights.postgres(context.database),
          person.id,
          rights.Publish,
          board,
        )
      {
        Ok(Nil) -> next(board, True)
        Error(rights.Denied) -> next(board, False)
        Error(rights.NotFound) | Error(rights.Invalid(_)) ->
          reply.refuse(sessions.UnknownSession)
        Error(rights.TryAgain) -> reply.problem("try_again", 503)
        Error(rights.Failed(detail)) -> reply.defect("board role: " <> detail)
        Error(rights.TeamExists)
        | Error(rights.RoleChanged)
        | Error(rights.LastAdministrator)
        | Error(rights.AdministratorExists) ->
          reply.defect("unexpected board role refusal")
      }
    }
    _ -> wisp.not_found()
  }
}

pub fn setting(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use board, allowed <- scope(context, person, values)
  case task_models.setting(context.database, board) {
    Ok(model) ->
      reply.ok(
        [
          #("model", json.nullable(model, json.string)),
          #("models", json.array(card_model.names(context), json.string)),
          #("can_edit", json.bool(allowed)),
        ],
        200,
      )
    Error(reason) -> task_answer.refused(reason)
  }
}

pub fn denied(
  context: Context,
  person: Person,
  board: String,
  name: String,
) -> Response {
  record.keep(
    context,
    record.action(audit.Person(person.id), None, name, board, audit.Denied),
  )
  reply.problem("not_allowed", 403)
}

pub fn configure(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use board, allowed <- scope(context, person, values)
  use <- bool.lazy_guard(!allowed, fn() {
    denied(context, person, board, "board.model")
  })
  use key <- turn_access.require_key(request)
  use body <- wisp.require_json(request)
  case decode.run(body, decode.at(["model"], decode.optional(decode.string))) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(model) -> {
      let key = shared.digest([board, person.id, key])
      use tx <- change(context, person, "board.model", board, model)
      task_models.configure(tx, board, model, key)
    }
  }
}

fn choice() -> decode.Decoder(#(Option(String), Int)) {
  use model <- decode.field("model", decode.optional(decode.string))
  use revision <- decode.field("revision", decode.int)
  decode.success(#(model, revision))
}

pub fn choose(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use board, task <- task_thread_api.on_board(context, person, values)
  use key <- turn_access.require_key(request)
  use body <- wisp.require_json(request)
  case decode.run(body, choice()) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(#(model, revision)) -> {
      let key = shared.digest([board, task, person.id, key])
      use tx <- change(context, person, "task.model", "task/" <> task, model)
      task_models.choose(tx, board, task, revision, model, key)
    }
  }
}

/// Validate new writes before commit. An acknowledged choice can still be
/// replayed after the operator removes the model, without restoring it.
pub fn change(
  context: Context,
  person: Person,
  name: String,
  target: String,
  model: Option(String),
  write: fn(pog.Connection) -> Result(tasks.Outcome, tasks.Refusal),
) -> Response {
  let changed = {
    use tx <- storage.transaction(context.database, tasks.failure)
    use outcome <- result.try(write(tx))
    use <- bool.guard(outcome == tasks.Repeated, Ok(outcome))
    use _ <- result.try(card_model.validate(context, model))
    audit.record_action(
      tx,
      record.action(audit.Person(person.id), None, name, target, audit.Done),
    )
    |> result.map_error(tasks.failure)
    |> result.replace(outcome)
  }
  case changed {
    Ok(outcome) -> reply.ok([replayed(outcome)], 200)
    Error(reason) -> task_answer.refused(reason)
  }
}

fn replayed(outcome: tasks.Outcome) -> #(String, json.Json) {
  reply.replayed(case outcome {
    tasks.Repeated -> reply.Replayed
    tasks.Applied -> reply.Applied
  })
}

pub fn attempts(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [task] ->
      case attempt_history.personal(context, "person/" <> person.id, task) {
        Ok(attempts) -> reply.ok([#("attempts", attempts)], 200)
        Error(reason) -> task_answer.refused(reason)
      }
    _ -> wisp.not_found()
  }
}

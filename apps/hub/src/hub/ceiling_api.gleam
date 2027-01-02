//// The limits of a team and of a card in the public API. As with the settings
//// of a person, only somebody in their own browser changes one: an
//// agent that holds a token or a key must not widen what it may do.

import audit
import autonomy_ceiling
import gleam/dict
import gleam/dynamic/decode
import gleam/http.{type Method, Get, Put}
import gleam/json
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/access
import hub/autonomy
import hub/autonomy_api
import hub/context.{type Context}
import hub/record
import hub/reply
import hub/task_answer
import hub/team_board/card_limit
import people.{type Person}
import person_autonomy.{type Level, CriticalOnly, Unlimited}
import rights
import storage
import tasks
import wisp.{type Request, type Response}

/// Each with its path below `/api/v1`.
pub fn operations() -> List(#(Method, List(String), autonomy_api.Operation)) {
  let card = ["board", "{task}", "autonomy"]
  let browser = autonomy_api.in_browser
  [
    #(Get, ["teams", "{team}", "autonomy"], read_team),
    #(Put, ["teams", "{team}", "autonomy"], browser(put_team)),
    #(Put, card, browser(put_card)),
    #(Put, ["teams", "{team}", ..card], browser(put_card)),
  ]
}

fn read_team(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [team] -> {
      use <- access.require_member(context, person, team)
      let board = "team/" <> team
      case autonomy_ceiling.of_board(context.database, board) {
        Error(failure) -> failed(failure)
        Ok(limits) -> {
          let installation = autonomy.ceiling(context.autonomy)
          reply.ok(
            [
              #("installation", card_limit.level(installation)),
              #("team", card_limit.optional(limits.board)),
              #(
                "effective",
                card_limit.level(person_autonomy.strictest(
                  installation,
                  limits.board,
                )),
              ),
              #("may_edit", json.bool(leads(context, person, board) == Ok(Nil))),
            ],
            200,
          )
        }
      }
    }
    _ -> wisp.not_found()
  }
}

/// Whoever publishes for the team sets its limits: a lead, not each member.
fn leads(
  context: Context,
  person: Person,
  board: String,
) -> Result(Nil, rights.Refusal) {
  rights.check(
    rights.postgres(context.database),
    person: person.id,
    action: rights.Publish,
    scope: board,
  )
}

fn put_team(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [team] -> {
      use <- access.require_member(context, person, team)
      let board = "team/" <> team
      let set = fn() {
        use level <- wanted(request)
        let name = "autonomy.team_limit_changed"
        change(context, person, board, None, level, name, board)
      }
      case leads(context, person, board) {
        Ok(Nil) -> set()
        Error(refusal) ->
          case refusal == rights.TryAgain {
            True -> reply.problem("try_again", 503)
            False -> {
              let name = "autonomy.team_limit_changed"
              record.keep(
                context,
                record.action(
                  audit.Person(person.id),
                  None,
                  name,
                  board,
                  audit.Denied,
                ),
              )
              reply.problem("forbidden", 403)
            }
          }
      }
    }
    _ -> wisp.not_found()
  }
}

/// Of a personal card its owner, of a card of a team each member, as for its
/// other settings. Neither gets past the limit of the team.
fn put_card(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [task] -> set_card(request, context, person, "person/" <> person.id, task)
    [team, task] -> {
      use <- access.require_member(context, person, team)
      set_card(request, context, person, "team/" <> team, task)
    }
    _ -> wisp.not_found()
  }
}

fn set_card(
  request: Request,
  context: Context,
  person: Person,
  board: String,
  task: String,
) -> Response {
  use level <- wanted(request)
  case tasks.get(tasks.postgres(context.database), board, task) {
    Error(refusal) -> task_answer.refused(refusal)
    Ok(_) -> {
      let name = "autonomy.card_limit_changed"
      change(context, person, board, Some(task), level, name, "task/" <> task)
    }
  }
}

/// Null takes the limit away.
fn wanted(request: Request, next: fn(Level) -> Response) -> Response {
  use body <- wisp.require_json(request)
  let word = decode.at(["level"], decode.optional(decode.string))
  case decode.run(body, word) {
    Ok(None) -> next(Unlimited)
    Ok(Some(word)) ->
      case person_autonomy.level(word) {
        // `critical` is a limit of the company alone.
        Ok(level) if level != Unlimited && level != CriticalOnly -> next(level)
        Ok(_) | Error(person_autonomy.UnknownLevel) ->
          reply.problem("invalid_body", 422)
      }
    Error(_) -> reply.problem("invalid_body", 422)
  }
}

/// The limit and its entry in the action log are written together.
fn change(
  context: Context,
  person: Person,
  board: String,
  task: Option(String),
  level: Level,
  name: String,
  target: String,
) -> Response {
  let written = {
    use tx <- storage.transaction(context.database, fn(failure) { failure })
    use before <- result.try(autonomy_ceiling.set(tx, board:, task:, level:))
    let word = fn(level) { audit.Code(person_autonomy.level_word(level)) }
    audit.record_action(
      tx,
      audit.Action(
        ..record.action(audit.Person(person.id), None, name, target, audit.Done),
        facts: dict.from_list([
          #("from", word(before)),
          #("to", word(level)),
          ..case task {
            // The target of the team is its board.
            None -> []
            Some(_) -> [#("board", audit.Code(board))]
          }
        ]),
      ),
    )
  }
  case written {
    Ok(Nil) -> wisp.response(204)
    Error(failure) -> failed(failure)
  }
}

fn failed(failure: storage.Failure) -> Response {
  case failure {
    storage.Unavailable -> reply.problem("try_again", 503)
    storage.Constraint(detail) | storage.Defect(detail) ->
      reply.defect("autonomy limit: " <> detail)
  }
}

//// The steps of a turn by the page. A reader that follows the turn asks again
//// with the cursor of the last answer and gets only what is new or changed.

import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/api_caller.{type Caller}
import hub/context.{type Context}
import hub/key_access
import hub/reply
import hub/steps.{type Cursor}
import hub/steps_json
import pog
import storage
import turn_calls
import turn_journals
import wisp.{type Request, type Response}

const usual_limit = 100

const highest_limit = 200

/// Each read shows texts of the conversation: the check of the turn records it.
pub fn read(
  request: Request,
  context: Context,
  caller: Caller,
  values: List(String),
) -> Response {
  let turn_id = list.first(values) |> result.unwrap("")
  case key_access.may_read_turn(context, caller, turn_id) {
    Error(_) -> reply.problem("try_again", 503)
    Ok(None) -> reply.problem("unknown_turn", 404)
    Ok(Some(_)) ->
      case after(request), limit(request) {
        None, _ -> reply.problem("invalid_after", 422)
        _, None -> reply.problem("invalid_limit", 422)
        Some(after), Some(limit) ->
          case page(context, turn_id, after, limit) {
            Ok(response) -> response
            Error(failure) -> steps_json.not_read(failure)
          }
      }
  }
}

fn page(
  context: Context,
  turn_id: String,
  after: Cursor,
  limit: Int,
) -> Result(Response, storage.Failure) {
  // The reply, its calls and the questions about them must be of one moment.
  storage.snapshot(context.database, read_page(_, turn_id, after, limit))
  |> result.flatten
}

fn read_page(
  database: pog.Connection,
  turn_id: String,
  after: Cursor,
  limit: Int,
) -> Result(Response, storage.Failure) {
  use calls <- result.try(turn_calls.list(database, turn_id))
  use journal <- result.try(turn_journals.read(database, turn_id, steps.kinds))
  let #(page, next, more) = steps.page(steps.all(journal, calls), after, limit)
  use listed <- result.map(steps_json.listed(database, turn_id, page))
  reply.ok(
    [
      #("steps", listed),
      #("next", json.string(steps.cursor_text(next))),
      #("more", json.bool(more)),
    ],
    200,
  )
}

fn after(request: Request) -> Option(Cursor) {
  case list.key_find(wisp.get_query(request), "after") {
    Error(Nil) -> Some(steps.start)
    Ok(text) -> steps.parse_cursor(text)
  }
}

fn limit(request: Request) -> Option(Int) {
  case list.key_find(wisp.get_query(request), "limit") {
    Error(Nil) -> Some(usual_limit)
    Ok(text) ->
      case int.parse(text) {
        Ok(limit) if limit >= 1 && limit <= highest_limit -> Some(limit)
        _ -> None
      }
  }
}

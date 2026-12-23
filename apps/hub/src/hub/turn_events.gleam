//// The events of a turn over HTTP: server-sent events, resumed after a gap by
//// the `Last-Event-ID` header. Wisp cannot stream a body, so this route is
//// served to Mist directly and every other request goes to Wisp.

import audit
import gleam/bit_array
import gleam/bytes_tree
import gleam/crypto
import gleam/http.{Get}
import gleam/http/request.{type Request}
import gleam/http/response.{type Response}
import gleam/int
import gleam/json
import gleam/string
import hub/access
import hub/context.{type Context}
import hub/record
import hub/turn_events/stream
import mist
import people
import wisp

/// Where a reader starts: at the first event, after a number, or the header is
/// not a number of a position at all.
pub type Cursor {
  Start
  From(after: Int)
  Invalid
}

/// What a request needs before a stream can open.
pub type Plan {
  Stream
  NoContent
  Fail(status: Int, code: String)
}

pub fn cursor(header: Result(String, Nil)) -> Cursor {
  case header {
    Error(Nil) -> Start
    Ok(raw) ->
      case int.parse(string.trim(raw)) {
        Ok(after) if after >= 0 -> From(after)
        _ -> Invalid
      }
  }
}

/// The same comparison as `reply.require_token`, for a request that Mist
/// receives before Wisp sees it.
pub fn bearer_matches(header: Result(String, Nil), token: String) -> Bool {
  case header {
    Ok("Bearer " <> given) ->
      crypto.secure_compare(
        bit_array.from_string(given),
        bit_array.from_string(token),
      )
    _ -> False
  }
}

/// An ended turn with nothing after the position has no stream: `204` makes
/// `EventSource` stop reconnecting for good.
pub fn plan(result: Result(audit.Page, audit.Refusal)) -> Plan {
  case result {
    Ok(audit.Page(events: [], next: audit.Ended)) -> NoContent
    Ok(_) -> Stream
    Error(audit.UnknownTurn) -> Fail(404, "unknown_turn")
    Error(audit.UnknownSequence) -> Fail(409, "unknown_sequence")
    Error(audit.TryAgain) -> Fail(503, "try_again")
    Error(audit.Failed(detail:)) -> {
      wisp.log_error("audit: " <> detail)
      Fail(500, "internal")
    }
  }
}

/// Wraps the Wisp handler: the events route streams from Mist, the rest of
/// the hub answers through Wisp as before.
pub fn handler(
  wisp_handler: fn(Request(mist.Connection)) -> Response(mist.ResponseData),
  context: Context,
) -> fn(Request(mist.Connection)) -> Response(mist.ResponseData) {
  fn(request) {
    case route(request) {
      NotEvents -> wisp_handler(request)
      Events(turn_id) -> handle(request, context, turn_id)
    }
  }
}

type Route {
  NotEvents
  Events(String)
}

fn route(request: Request(mist.Connection)) -> Route {
  case request.path_segments(request) {
    ["api", "v1", "turns", turn_id, "events"] -> Events(turn_id)
    _ -> NotEvents
  }
}

fn handle(
  request: Request(mist.Connection),
  context: Context,
  turn_id: String,
) -> Response(mist.ResponseData) {
  let authorized =
    bearer_matches(
      request.get_header(request, "authorization"),
      context.access_token,
    )
  case authorized, request.method {
    False, _ -> {
      record.refused(context, "token.refused", "api/events")
      fail(401, "unauthorized")
    }
    True, Get ->
      case
        may_read(context, turn_id),
        cursor(request.get_header(request, "last-event-id"))
      {
        Error(Nil), _ -> fail(503, "try_again")
        Ok(False), _ -> fail(404, "unknown_turn")
        Ok(True), Invalid -> fail(422, "invalid_last_event_id")
        Ok(True), Start -> serve(request, context, turn_id, 0)
        Ok(True), From(after) -> serve(request, context, turn_id, after)
      }
    True, _ -> fail(405, "method_not_allowed")
  }
}

/// Whoever has the token acts as the local user.
fn may_read(context: Context, turn_id: String) -> Result(Bool, Nil) {
  access.may_open_stream(context, people.local_user, turn_id)
}

fn serve(
  request: Request(mist.Connection),
  context: Context,
  turn_id: String,
  after: Int,
) -> Response(mist.ResponseData) {
  case plan(audit.events_after(context.journal, turn_id:, after:)) {
    NoContent ->
      response.new(204) |> response.set_body(mist.Bytes(bytes_tree.new()))
    Fail(status:, code:) -> fail(status, code)
    Stream -> stream.open(request, context, people.local_user, turn_id, after)
  }
}

fn fail(status: Int, code: String) -> Response(mist.ResponseData) {
  let body =
    json.object([#("error", json.string(code))])
    |> json.to_string
    |> bytes_tree.from_string
  response.new(status)
  |> response.set_header("content-type", "application/json")
  |> response.set_body(mist.Bytes(body))
}

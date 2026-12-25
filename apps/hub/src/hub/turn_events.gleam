//// The events of a turn over HTTP: server-sent events, resumed after a gap by
//// the `Last-Event-ID` header. Wisp cannot stream a body, so this route is
//// served by Mist directly: `public_api` says which path comes here.

import audit
import gleam/bytes_tree
import gleam/http.{Get}
import gleam/http/request.{type Request}
import gleam/http/response.{type Response}
import gleam/int
import gleam/json
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/access
import hub/api_caller.{type Caller}
import hub/context.{type Context}
import hub/key_access
import hub/turn_events/stream
import mist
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

/// Reads the header `Last-Event-ID`.
pub fn cursor(header: Option(String)) -> Cursor {
  case header {
    None -> Start
    Some(raw) ->
      case int.parse(string.trim(raw)) {
        Ok(after) if after >= 0 -> From(after)
        _ -> Invalid
      }
  }
}

/// An ended turn with nothing after the position has no stream: `204` makes
/// `EventSource` stop reconnecting for good.
pub fn plan(result: Result(audit.Page, audit.Refusal)) -> Plan {
  case result {
    Ok(audit.Page(events: [], next: audit.Ended)) -> NoContent
    Ok(audit.Page(next: audit.Ended, ..))
    | Ok(audit.Page(next: audit.ReadOn(_), ..))
    | Ok(audit.Page(next: audit.Wait(_), ..)) -> Stream
    Error(audit.UnknownTurn) -> Fail(404, "unknown_turn")
    Error(audit.UnknownSequence) -> Fail(409, "unknown_sequence")
    Error(audit.TryAgain) -> Fail(503, "try_again")
    Error(audit.Failed(detail:)) -> {
      wisp.log_error("audit: " <> detail)
      Fail(500, "internal")
    }
  }
}

/// The streaming route of `public_api`: `values` holds the turn id of the path.
pub fn route(
  request: Request(mist.Connection),
  context: Context,
  values: List(String),
) -> Response(mist.ResponseData) {
  case values {
    [turn_id] -> handle(request, context, turn_id)
    _ -> response.new(404) |> response.set_body(mist.Bytes(bytes_tree.new()))
  }
}

/// Answers a request for the events of a turn, whatever its method. No answer
/// is for a cache.
pub fn handle(
  request: Request(mist.Connection),
  context: Context,
  turn_id: String,
) -> Response(mist.ResponseData) {
  case api_caller.admit(request, context, "api/events"), request.method {
    Error(api_caller.Refused(status:, code:)), _ -> fail(status, code)
    Ok(caller), Get -> read(request, context, caller, turn_id)
    Ok(_), _ -> fail(405, "method_not_allowed")
  }
  |> response.set_header("cache-control", "no-store")
}

fn read(
  request: Request(mist.Connection),
  context: Context,
  caller: Caller,
  turn_id: String,
) -> Response(mist.ResponseData) {
  let may = {
    use session_id <- access.may_open_stream(context, turn_id)
    use reader <- result.try(key_access.reader(context, caller, session_id))
    case reader {
      None -> Ok(None)
      Some(reader) -> {
        let person = api_caller.person(caller)
        key_access.recorded(context, person, reader)
        |> result.replace(Some(reader))
      }
    }
  }
  case may {
    Error(_) -> fail(503, "try_again")
    Ok(None) -> fail(404, "unknown_turn")
    Ok(Some(session_id)) ->
      case cursor(header(request, "last-event-id")) {
        Invalid -> fail(422, "invalid_last_event_id")
        Start -> serve(request, context, caller, session_id, turn_id, 0)
        From(after) ->
          serve(request, context, caller, session_id, turn_id, after)
      }
  }
}

fn header(request: Request(mist.Connection), name: String) -> Option(String) {
  request.get_header(request, name) |> option.from_result
}

fn serve(
  request: Request(mist.Connection),
  context: Context,
  caller: Caller,
  session_id: String,
  turn_id: String,
  after: Int,
) -> Response(mist.ResponseData) {
  case plan(audit.events_after(context.journal, turn_id:, after:)) {
    NoContent ->
      response.new(204) |> response.set_body(mist.Bytes(bytes_tree.new()))
    Fail(status:, code:) -> fail(status, code)
    Stream -> stream.open(request, context, caller, session_id, turn_id, after)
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

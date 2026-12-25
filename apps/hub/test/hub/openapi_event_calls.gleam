//// The calls of the event stream, which Mist serves: through a real server.

import gleam/int
import gleam/list
import gleam/option.{None}
import gleam/string
import hub/context.{type Context}
import hub/live
import hub/openapi.{type Operation}
import hub/openapi_broken as broken
import hub/openapi_calls
import hub/support
import rights
import sessions
import shellout

/// One request to a server, and its answer checked against the document. The
/// time limit ends a stream that stays open.
fn expect(
  url: String,
  of: Operation,
  status: Int,
  arguments: List(String),
) -> #(Int, String) {
  let arguments = ["--silent", "--include", "--max-time", "3", ..arguments]
  let output = case
    shellout.command(
      run: "curl",
      with: list.append(arguments, [url]),
      in: ".",
      opt: [],
    )
  {
    Ok(output) | Error(#(28, output)) -> output
    Error(#(code, output)) ->
      panic as { "curl " <> int.to_string(code) <> ": " <> output }
  }
  let assert Ok(#(head, body)) = string.split_once(output, "\r\n\r\n")
  let assert [first, ..headers] = string.split(head, "\r\n")
  let assert [_, code, ..] = string.split(first, " ")
  let assert Ok(found) = int.parse(code)
  assert found == status as output
  let content_type =
    list.find_map(headers, fn(header) {
      case string.split_once(header, ": ") {
        Ok(#(name, value)) ->
          case string.lowercase(name) {
            "content-type" -> Ok(value)
            _ -> Error(Nil)
          }
        Error(Nil) -> Error(Nil)
      }
    })
    |> option.from_result
  openapi.check_answer(of, found, content_type, body)
}

fn token() -> List(String) {
  ["--header", "authorization: Bearer " <> support.access_token]
}

fn after(position: String) -> List(String) {
  ["--header", "last-event-id: " <> position, ..token()]
}

/// The data of each event of a stream against `x-event-data`.
fn check_events(of: Operation, body: String) -> Nil {
  let doc = openapi.document()
  let schema =
    openapi.at(openapi.operation(doc, of), [
      "responses", "200", "content", "text/event-stream", "x-event-data",
    ])
  let data =
    string.split(body, "\n")
    |> list.filter_map(fn(line) {
      case line {
        "data: " <> data -> Ok(data)
        _ -> Error(Nil)
      }
    })
  assert data != [] as body
  use event <- list.each(data)
  assert openapi.errors(doc, schema, openapi.parse(event)) == [] as event
}

fn events_url(server: String, turn_id: String) -> String {
  server <> "/api/v1/turns/" <> turn_id <> "/events"
}

fn serve(context: Context) -> String {
  live.serve(context)
}

pub fn read_events(of: Operation) -> Nil {
  use db <- support.with_database
  let context = support.hub(db, None)
  let turn = support.claimed(context, support.fresh("s"))
  let assert Ok(_) =
    sessions.fail_turn(
      context.turns,
      turn_id: turn.id,
      claim_number: 1,
      code: "broken",
    )
  let server = serve(context)
  let url = events_url(server, turn.id)
  let streamed = expect(url, of, 200, token())
  check_events(of, streamed.1)
  // The number of the last event of the stream.
  let assert Ok(last) =
    string.split(streamed.1, "\n")
    |> list.filter_map(fn(line) {
      case line {
        "id: " <> number -> Ok(number)
        _ -> Error(Nil)
      }
    })
    |> list.last
  let away = serve(broken.owner_fails(context, rights.TryAgain))
  use defect <- broken.journal_defect(context)
  openapi_calls.covered(of, [
    streamed,
    expect(url, of, 204, after(last)),
    expect(url, of, 401, []),
    expect(events_url(server, support.fresh("turn")), of, 404, token()),
    expect(url, of, 405, ["--request", "POST", ..token()]),
    expect(url, of, 409, after("1000000")),
    expect(url, of, 422, after("x")),
    expect(events_url(serve(defect), turn.id), of, 500, token()),
    expect(events_url(away, turn.id), of, 503, token()),
  ])
}

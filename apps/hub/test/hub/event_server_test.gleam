//// The dedicated event listener over HTTP, including paths a normal router
//// would normalize and requests that must never reach another handler.

import ffi
import gleam/list
import gleam/option.{None, Some}
import hub/context.{type Context, Context}
import hub/cookies
import hub/event_server
import hub/live
import hub/support
import people
import sessions
import shellout
import storage

fn serve(context: Context) -> String {
  live.start(event_server.handle(_, ffi.share(context)))
}

fn status(
  server: String,
  method: String,
  path: String,
  headers: List(String),
) -> String {
  let assert Ok(code) =
    shellout.command(
      run: "curl",
      with: [
        "--silent",
        "--path-as-is",
        "--max-time",
        "3",
        "--request",
        method,
        "--output",
        "/dev/null",
        "--write-out",
        "%{http_code}",
        server <> path,
        ..list.flat_map(headers, fn(header) { ["--header", header] })
      ],
      in: ".",
      opt: [],
    )
  code
}

pub fn only_health_and_exact_event_gets_are_routed_test() -> Nil {
  use database <- support.with_database
  let server = serve(support.hub(database, None))
  let events = "/api/v1/turns/t/events"
  assert status(server, "GET", "/healthz", []) == "200"
  assert status(server, "GET", events, []) == "401"
  use #(method, path) <- list.each([
    #("GET", "/v1/models"),
    #("POST", "/v1/chat/completions"),
    #("POST", "/internal/v1/turns/claim"),
    #("POST", "/internal/v1/turns/signals"),
    #("POST", "/internal/v1/turns/t/events"),
    #("POST", "/api/v1/sessions/s/messages"),
    #("GET", "/api/v1/sessions/s"),
    #("GET", "/.well-known/jwks.json"),
    #("GET", "/"),
    #("POST", "/healthz"),
    #("POST", events),
    #("DELETE", events),
    #("GET", events <> "/"),
    #("GET", events <> "/more"),
    #("GET", "/api/v1/turns//events"),
    #("GET", "/api/v1/turns/./events"),
    #("GET", "/api/v1/turns/../events"),
    #("GET", "/api//v1/turns/t/events"),
    #("GET", "/other/.." <> events),
  ])
  assert status(server, method, path, []) == "404"
}

pub fn events_resume_with_the_same_browser_session_and_require_audit_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let turn = support.claimed(context, support.fresh("events"))
  let assert Ok(_) = sessions.fail_turn(context.turns, turn.id, 1, "finished")
  let server = serve(context)
  let assert live.Read(200, events, live.Hub) =
    live.read(server, turn.id, support.access_token, None, 3)
  let assert Ok(last) = list.last(events)
  assert live.read(server, turn.id, support.access_token, Some(last.id), 3)
    == live.Read(204, [], live.Hub)
  let assert Ok(people.SignedIn(cookie:, ..)) =
    people.sign_in_local(context.people)
  let headers = ["cookie: kumonren=" <> cookies.value(cookie)]
  let path = "/api/v1/turns/" <> turn.id <> "/events"
  assert status(server, "GET", path, headers) == "200"
  let unavailable =
    serve(Context(..context, record: fn(_) { Error(storage.Unavailable) }))
  // The read of a moment ago stands for the hour; a new one needs its entry.
  assert status(unavailable, "GET", path, headers) == "200"
  let unread = support.claimed(context, support.fresh("events"))
  let unread_path = "/api/v1/turns/" <> unread.id <> "/events"
  assert status(unavailable, "GET", unread_path, headers) == "503"
  let assert Ok(Nil) = people.sign_out(context.people, cookie:)
  assert status(server, "GET", path, headers) == "401"
}

//// The calls that read and change a personal conversation and its turns.

import gleam/http.{Get}
import gleam/json
import gleam/option.{None, Some}
import gleam/string
import hub/agent_support
import hub/api_session_support
import hub/company_people
import hub/context.{type Context, Context}
import hub/openapi.{type Operation}
import hub/openapi_broken as broken
import hub/openapi_calls
import hub/openapi_command_calls
import hub/openapi_erase_calls
import hub/openapi_file_calls
import hub/send_support
import hub/support
import rights
import sessions
import storage
import wisp.{type Request}
import wisp/simulate

pub fn own_commands(of: Operation) -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let root = "/api/v1/sessions/"
  openapi_command_calls.command_calls(
    of,
    context,
    root,
    root <> foreign(context),
    broken.owner_fails(context, _),
  )
}

pub fn own_erasure(of: Operation) -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let root = "/api/v1/sessions/"
  openapi_erase_calls.conversation(of, context, root, root <> foreign(context))
}

/// The name of a conversation that the local user may not use.
pub fn foreign(context: Context) -> String {
  let person = company_people.someone(context.database, "Stranger")
  let assert Ok(session) =
    context.conversations.open(person.id, "theirs", support.fresh("s"))
  session
}

pub fn own_files(of: Operation) -> Nil {
  use database <- support.with_database
  let context = support.with_sandboxes(support.hub(database, None))
  let root = "/api/v1/sessions/"
  let foreign = root <> foreign(context)
  openapi_file_calls.file_calls(
    of,
    openapi_file_calls.Place(context, root, foreign),
  )
}

pub fn send_message(of: Operation) -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let session = support.fresh("s")
  let path = fn(name) { "/api/v1/sessions/" <> name <> "/messages" }
  let message = fn(name, key, text) {
    openapi_calls.post(path(name), key, [#("text", json.string(text))])
  }
  let request = message(session, "r-1", "Hello")
  let with_agent = fn(name, agent) {
    openapi_calls.post(path(name), "r-1", [
      #("text", json.string("Hello")),
      #("agent", json.string(agent)),
    ])
  }
  let try = fn(context, status, request) {
    openapi_calls.expect(context, of, status, request)
  }
  let agent = support.fresh("a")
  agent_support.publish(database, "company", agent, 1, "", "Help.")
  let talked = support.fresh("s")
  let answers = [
    try(context, 202, with_agent(talked, "company/" <> agent)),
    try(context, 409, with_agent(talked, "company/another")),
    try(context, 404, with_agent(support.fresh("s"), "company/another")),
    try(context, 202, request),
    try(context, 202, request),
    try(context, 412, openapi_calls.switch_model(path(session))),
    try(context, 409, message(session, "r-1", "Other")),
    try(
      broken.accept_fails(context, sessions.TurnIdReused),
      409,
      message(session, "r-2", "Hello"),
    ),
    try(context, 401, openapi_calls.without_token(request)),
    try(context, 403, api_session_support.without_form_key(context, request)),
    try(context, 404, message(foreign(context), "r-1", "Hello")),
    try(
      context,
      400,
      openapi_calls.raw(openapi_calls.post(path(session), "r-3", []), "{"),
    ),
    try(context, 413, message(session, "r-3", string.repeat("a", 200_000))),
    try(context, 415, simulate.string_body(request, "Hello")),
    try(context, 422, openapi_calls.post(path(session), "r-3", [])),
    try(context, 422, message("a.b", "r-3", "Hello")),
    try(context, 422, message(session, "a.b", "Hello")),
    try(context, 422, message(session, "r-3", "  ")),
    try(context, 422, message(session, "r-3", "a\u{0000}")),
    try(context, 422, message(session, "r-3", string.repeat("a", 32_001))),
    try(context, 422, openapi_calls.with_unknown_file(path(session), 1)),
    try(context, 422, openapi_calls.with_unknown_file(path(session), 11)),
    try(broken.accept_fails(context, sessions.InvalidSandboxName), 422, request),
    try(
      broken.accept_fails(context, sessions.StoreDefect("synthetic")),
      500,
      request,
    ),
    try(broken.accept_fails(context, sessions.TryAgain), 503, request),
  ]
  openapi_calls.covered(of, answers)
}

fn read_path(session: String) -> String {
  "/api/v1/sessions/" <> session
}

pub fn read_session(of: Operation) -> Nil {
  use hub <- send_support.hub(Ok("delivered"))
  let context = hub.context
  let read = fn(context, status, session) {
    openapi_calls.expect(
      context,
      of,
      status,
      openapi_calls.get(read_path(session)),
    )
  }
  // A card of a waiting turn.
  let #(waiting, _, _) = send_support.asked(context)
  let shown = read(context, 200, waiting)
  assert string.contains(shown.1, "\"approval\":{")
  // Running with a correction, then each way to end.
  let session = support.fresh("s")
  let turn = support.claimed(context, session)
  let assert #(202, _) =
    support.send(
      context,
      openapi_calls.post(read_path(session) <> "/messages", "r-2", [
        #("text", json.string("Correction")),
      ]),
    )
  let running = read(context, 200, session)
  assert string.contains(running.1, "\"correction_read\":false")
  let done = support.fresh("s")
  let finished = support.claimed(context, done)
  let assert Ok(_) =
    sessions.complete_turn(
      context.turns,
      turn_id: finished.id,
      claim_number: 1,
      answer: "Answer",
      private_draft: "Draft",
    )
  let answered = read(context, 200, done)
  assert string.contains(answered.1, "\"state\":\"done\"")
  let assert #(200, _) =
    support.call(context, turn, turn.token, "fail", "f", [
      #("code", json.string("engine_died")),
    ])
  let failed = read(context, 200, session)
  assert string.contains(failed.1, "\"state\":\"failed\"")
  openapi_calls.covered(of, [
    shown,
    failed,
    openapi_calls.expect(
      context,
      of,
      401,
      openapi_calls.without_token(openapi_calls.get(read_path(done))),
    ),
    read(context, 404, support.fresh("s")),
    read(context, 422, "a.b"),
    read(broken.cost_fails(context, storage.Defect("synthetic")), 500, done),
    read(broken.cost_fails(context, storage.Unavailable), 503, done),
  ])
}

fn stop_request(session: String, turn_id: String) -> Request {
  openapi_calls.post(
    read_path(session) <> "/turns/" <> turn_id <> "/stop",
    "s",
    [],
  )
}

fn turn_of(context: Context, session: String) -> String {
  let assert Ok([sessions.Entry(turn: Some(turn), ..)]) =
    sessions.read_session(context.turns, session_id: session)
  turn.turn_id
}

pub fn steps(of: Operation) -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let turn = support.claimed(context, support.fresh("s"))
  let request = fn(turn_id, query) {
    openapi_calls.get("/api/v1/turns/" <> turn_id <> "/steps" <> query)
  }
  let read = fn(context, status, turn_id, query) {
    openapi_calls.expect(context, of, status, request(turn_id, query))
  }
  let away = broken.owner_fails(context, rights.TryAgain)
  // The tables are gone once the reader is let in.
  use defect, lose_tables <- broken.database_defect_later(context)
  let right = fn(session_id) {
    lose_tables()
    context.conversations.right(session_id)
  }
  let conversations = context.Conversations(..context.conversations, right:)
  let defect = Context(..defect, conversations:)
  openapi_calls.covered(of, [
    read(context, 200, turn.id, "?after=1.2.3&limit=200"),
    openapi_calls.expect(
      context,
      of,
      401,
      openapi_calls.without_token(request(turn.id, "")),
    ),
    read(context, 404, support.fresh("turn"), ""),
    read(context, 422, turn.id, "?after=1.2"),
    read(context, 422, turn.id, "?limit=201"),
    read(defect, 500, turn.id, ""),
    read(away, 503, turn.id, ""),
  ])
}

pub fn stop_turn(of: Operation) -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let stop = fn(context, status, session, turn_id) {
    openapi_calls.expect(context, of, status, stop_request(session, turn_id))
  }
  let queued = support.fresh("s")
  let assert #(202, _) = support.message(context, queued, "Hello")
  let id = turn_of(context, queued)
  let stopped = stop(context, 200, queued, id)
  let session = support.fresh("s")
  let turn = support.claimed(context, session)
  let stopping = stop(context, 200, session, turn.id)
  assert stopping.1 == "{\"state\":\"stopping\"}"
  let read =
    openapi_calls.expect(
      context,
      openapi.documented(Get, "/api/v1/sessions/{name}"),
      200,
      openapi_calls.get(read_path(session)),
    ).1
  assert string.contains(read, "\"state\":\"stopping\"")
  let failed = support.fresh("s")
  let ended = support.claimed(context, failed)
  let assert Ok(_) =
    sessions.fail_turn(
      context.turns,
      turn_id: ended.id,
      claim_number: 1,
      code: "broken",
    )
  openapi_calls.covered(of, [
    stopped,
    stopping,
    stop(context, 409, failed, ended.id),
    openapi_calls.expect(
      context,
      of,
      401,
      openapi_calls.without_token(stop_request(queued, id)),
    ),
    openapi_calls.expect(
      context,
      of,
      403,
      api_session_support.without_form_key(context, stop_request(queued, id)),
    ),
    stop(context, 404, support.fresh("s"), id),
    stop(context, 404, queued, support.fresh("turn")),
    stop(context, 422, "a.b", id),
    stop(context, 422, queued, "a.b"),
    stop(
      broken.owner_fails(context, rights.Failed("synthetic")),
      500,
      queued,
      id,
    ),
    stop(broken.owner_fails(context, rights.TryAgain), 503, queued, id),
  ])
}

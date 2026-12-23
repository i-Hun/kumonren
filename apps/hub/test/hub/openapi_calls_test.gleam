//// Every operation of `docs/openapi.json` through the router: success and each
//// error. An operation must show every status that the document lists for it.

import approvals
import gleam/erlang/process
import gleam/http.{Get, Post}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None}
import gleam/string
import hub/company_people.{someone}
import hub/context.{type Context}
import hub/openapi.{type Operation, Operation}
import hub/openapi_broken as broken
import hub/send_support
import hub/support.{type Turn}
import people
import rights
import sessions
import storage
import wisp.{type Request}
import wisp/simulate

fn send_message() -> Operation {
  Operation(Post, "/api/v1/sessions/{name}/messages")
}

fn read_session() -> Operation {
  Operation(Get, "/api/v1/sessions/{name}")
}

fn stop_turn() -> Operation {
  Operation(Post, "/api/v1/sessions/{name}/turns/{turn_id}/stop")
}

fn answer_card() -> Operation {
  Operation(Post, "/api/v1/sessions/{name}/turns/{turn_id}/approvals/{id}")
}

fn read_board() -> Operation {
  Operation(Get, "/api/v1/board")
}

/// Calls, checks the status and remembers it.
fn expect(
  context: Context,
  of: Operation,
  status: Int,
  request: Request,
) -> #(Int, String) {
  let #(found, body) = openapi.call(context, of, request)
  assert found == status as body
  #(status, body)
}

fn covered(of: Operation, answers: List(#(Int, String))) -> Nil {
  let seen =
    list.map(answers, fn(answer) { answer.0 })
    |> list.unique
    |> list.sort(int.compare)
  assert seen == openapi.documented_statuses(openapi.document(), of)
}

fn get(path: String) -> Request {
  simulate.request(Get, path)
  |> simulate.header("authorization", "Bearer " <> support.access_token)
}

fn post(
  path: String,
  key: String,
  body: List(#(String, json.Json)),
) -> Request {
  support.post(path, support.access_token, key, body)
}

fn without_token(request: Request) -> Request {
  simulate.header(request, "authorization", "Bearer wrong")
}

fn raw(request: Request, text: String) -> Request {
  simulate.string_body(request, text)
  |> simulate.header("content-type", "application/json")
}

/// The name of a conversation that the local user may not use.
fn foreign(context: Context) -> String {
  let person = someone(context.db, "Stranger")
  let assert Ok(session) =
    context.conversations.open(person.id, "theirs", support.fresh("s"))
  session
}

pub fn send_message_test() {
  use db <- support.with_database
  let context = support.hub(db, None)
  let session = support.fresh("s")
  let path = fn(name) { "/api/v1/sessions/" <> name <> "/messages" }
  let message = fn(name, key, text) {
    post(path(name), key, [#("text", json.string(text))])
  }
  let request = message(session, "r-1", "Hello")
  let try = fn(context, status, request) {
    expect(context, send_message(), status, request)
  }
  let answers = [
    try(context, 202, request),
    try(context, 202, request),
    try(context, 409, message(session, "r-1", "Other")),
    try(
      broken.accept_fails(context, sessions.TurnIdReused),
      409,
      message(session, "r-2", "Hello"),
    ),
    try(context, 401, without_token(request)),
    try(context, 404, message(foreign(context), "r-1", "Hello")),
    try(context, 400, raw(post(path(session), "r-3", []), "{")),
    try(context, 413, message(session, "r-3", string.repeat("a", 200_000))),
    try(context, 415, simulate.string_body(request, "Hello")),
    // Without the required field of the schema.
    try(context, 422, post(path(session), "r-3", [])),
    try(context, 422, message("a.b", "r-3", "Hello")),
    try(context, 422, message(session, "a.b", "Hello")),
    try(context, 422, message(session, "r-3", "  ")),
    try(context, 422, message(session, "r-3", "a\u{0000}")),
    try(context, 422, message(session, "r-3", string.repeat("a", 32_001))),
    try(broken.accept_fails(context, sessions.InvalidSandboxName), 422, request),
    try(
      broken.accept_fails(context, sessions.StoreDefect("synthetic")),
      500,
      request,
    ),
    try(broken.accept_fails(context, sessions.TryAgain), 503, request),
  ]
  covered(send_message(), answers)
}

fn read_path(session: String) -> String {
  "/api/v1/sessions/" <> session
}

pub fn read_session_test() {
  use hub <- send_support.hub(Ok("delivered"))
  let context = hub.context
  let read = fn(context, status, session) {
    expect(context, read_session(), status, get(read_path(session)))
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
      post(read_path(session) <> "/messages", "r-2", [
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
  covered(read_session(), [
    shown,
    failed,
    expect(context, read_session(), 401, without_token(get(read_path(done)))),
    read(context, 404, support.fresh("s")),
    read(context, 422, "a.b"),
    read(broken.cost_fails(context, storage.Defect("synthetic")), 500, done),
    read(broken.cost_fails(context, storage.Unavailable), 503, done),
  ])
}

fn stop_request(session: String, turn_id: String) -> Request {
  post(read_path(session) <> "/turns/" <> turn_id <> "/stop", "s", [])
}

fn turn_of(context: Context, session: String) -> String {
  let assert Ok([sessions.Entry(turn: option.Some(turn), ..)]) =
    sessions.read_session(context.turns, session_id: session)
  turn.turn_id
}

pub fn stop_turn_test() {
  use db <- support.with_database
  let context = support.hub(db, None)
  let stop = fn(context, status, session, turn_id) {
    expect(context, stop_turn(), status, stop_request(session, turn_id))
  }
  let queued = support.fresh("s")
  let assert #(202, _) = support.message(context, queued, "Hello")
  let id = turn_of(context, queued)
  let stopped = stop(context, 200, queued, id)
  let session = support.fresh("s")
  let turn = support.claimed(context, session)
  let stopping = stop(context, 200, session, turn.id)
  assert stopping.1 == "{\"state\":\"stopping\"}"
  let read = expect(context, read_session(), 200, get(read_path(session))).1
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
  covered(stop_turn(), [
    stopped,
    stopping,
    stop(context, 409, failed, ended.id),
    expect(context, stop_turn(), 401, without_token(stop_request(queued, id))),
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

/// A running turn with a question for these people.
fn question(
  context: Context,
  approvers: List(String),
  seconds: Int,
) -> #(String, Turn, String, String) {
  let session = support.fresh("s")
  let turn = support.claimed(context, session)
  let id = support.fresh("card")
  let assert Ok(approvals.Waiting(digest)) =
    approvals.request(
      approvals.postgres(context.db),
      mode: approvals.AlwaysAsk,
      request_id: id,
      turn_id: turn.id,
      tool: "send",
      arguments: "{}",
      approvers:,
      ttl_seconds: seconds,
    )
  #(session, turn, id, digest)
}

fn card_path(session: String, turn_id: String, id: String) -> String {
  read_path(session) <> "/turns/" <> turn_id <> "/approvals/" <> id
}

fn decision(path: String, decision: String, digest: String) -> Request {
  post(path, "a", [
    #("decision", json.string(decision)),
    #("action_digest", json.string(digest)),
  ])
}

pub fn answer_card_test() {
  use db <- support.with_database
  let context = support.hub(db, None)
  let local = [people.local_user.id]
  let #(session, turn, id, digest) = question(context, local, 600)
  let path = card_path(session, turn.id, id)
  let approve = decision(path, "approve", digest)
  let try = fn(context, status, request) {
    expect(context, answer_card(), status, request)
  }
  let stale = try(context, 409, decision(path, "approve", "sha256:00"))
  let approved = try(context, 200, approve)
  let #(other, other_turn, other_id, other_digest) =
    question(context, ["somebody-else"], 600)
  let #(late, late_turn, late_id, late_digest) = question(context, local, 1)
  let late_request =
    decision(card_path(late, late_turn.id, late_id), "deny", late_digest)
  process.sleep(1200)
  let expired = try(context, 409, late_request)
  assert string.contains(expired.1, "approval_expired")
  let assert Ok(_) =
    sessions.fail_turn(
      context.turns,
      turn_id: late_turn.id,
      claim_number: 1,
      code: "broken",
    )
  covered(answer_card(), [
    stale,
    approved,
    expired,
    try(context, 200, approve),
    try(context, 409, decision(path, "deny", digest)),
    try(context, 409, late_request),
    try(
      context,
      403,
      decision(
        card_path(other, other_turn.id, other_id),
        "approve",
        other_digest,
      ),
    ),
    try(context, 401, without_token(approve)),
    try(context, 404, decision(card_path(other, turn.id, id), "deny", digest)),
    try(
      context,
      404,
      decision(card_path(support.fresh("s"), turn.id, id), "deny", digest),
    ),
    try(
      context,
      404,
      decision(card_path(session, turn.id, "none"), "deny", digest),
    ),
    try(context, 400, raw(post(path, "a", []), "{")),
    try(context, 413, decision(path, "approve", string.repeat("a", 200_000))),
    try(context, 415, simulate.string_body(approve, "approve")),
    // Without each required field of the schema.
    try(context, 422, post(path, "a", [#("decision", json.string("approve"))])),
    try(context, 422, post(path, "a", [#("action_digest", json.string("x"))])),
    try(context, 422, decision(path, "maybe", digest)),
    try(context, 422, decision(card_path("a.b", turn.id, id), "deny", digest)),
    try(broken.owner_fails(context, rights.Failed("synthetic")), 500, approve),
    try(broken.owner_fails(context, rights.TryAgain), 503, approve),
  ])
}

pub fn read_board_test() {
  use db <- support.with_database
  let context = support.hub(db, None)
  let turn = support.claimed(context, support.fresh("s"))
  let tool = fn(fields: List(#(String, String))) {
    let body = list.map(fields, fn(f) { #(f.0, json.string(f.1)) })
    let assert #(200, answer) =
      support.call(context, turn, turn.token, "tasks", support.fresh("k"), body)
    answer
  }
  // One open task, and a closed one that the list shows without its body.
  let title = support.fresh("Open")
  tool([#("action", "add"), #("title", title), #("body", "Text")])
  let added = tool([#("action", "add"), #("title", "Closed")])
  let assert Ok(id) = openapi.get(openapi.parse(added), ["task", "id"])
  let assert openapi.Text(id) = id
  tool([#("action", "done"), #("task", id)])
  let board = get("/api/v1/board")
  let shown = expect(context, read_board(), 200, board)
  assert string.contains(shown.1, title)
  let refused = expect(context, read_board(), 401, without_token(board))
  use away <- broken.boards_away(context)
  let unavailable = expect(away, read_board(), 503, board)
  use defect <- broken.boards_defect(context)
  covered(read_board(), [
    shown,
    refused,
    unavailable,
    expect(defect, read_board(), 500, board),
  ])
}

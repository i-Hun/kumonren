//// The event stream for a browser, through a real server.

import audit
import gleam/erlang/process
import gleam/http
import gleam/int
import gleam/list
import gleam/option.{None}
import gleam/string
import hub/action_log_support
import hub/api_session_support.{type Browser}
import hub/context.{type Context}
import hub/live
import hub/support
import people
import shellout

type Read {
  Read(status: Int, head: String, body: String, ended_by: live.EndedBy)
}

fn read(server: String, turn_id: String, headers: List(String)) -> Read {
  read_for(server, turn_id, headers, "2")
}

fn read_for(
  server: String,
  turn_id: String,
  headers: List(String),
  seconds: String,
) -> Read {
  let #(output, ended_by) = case
    shellout.command(
      run: "curl",
      with: list.flatten([
        ["--silent", "--no-buffer", "--include", "--max-time", seconds],
        headers,
        [server <> "/api/v1/turns/" <> turn_id <> "/events"],
      ]),
      in: ".",
      opt: [],
    )
  {
    Ok(output) -> #(output, live.Hub)
    Error(#(28, output)) -> #(output, live.Reader)
    Error(#(code, output)) ->
      panic as { "curl " <> int.to_string(code) <> ": " <> output }
  }
  let assert Ok(#(head, body)) = string.split_once(output, "\r\n\r\n")
  let assert "HTTP/1.1 " <> rest = head
  let assert Ok(status) = int.parse(string.slice(rest, 0, 3))
  let head = string.lowercase(head)
  assert string.contains(head, "no-store") as head
  Read(status:, head:, body:, ended_by:)
}

fn header(name: String, value: String) -> List(String) {
  ["--header", name <> ": " <> value]
}

fn cookie(browser: Browser) -> List(String) {
  header("cookie", browser.cookie)
}

fn sign_out(context: Context, browser: Browser) -> Nil {
  let request =
    api_session_support.ask(browser, http.Delete, "/api/v1/browser-session")
    |> api_session_support.with_key(browser.form_key)
  assert api_session_support.answer(context, request).status == 204
}

pub fn a_browser_opens_the_stream_with_its_session_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let turn = support.claimed(context, support.fresh("s"))
  let server = live.serve(context)
  let browser = api_session_support.sign_in(context)
  let shown = read(server, turn.id, cookie(browser))
  assert shown.status == 200
  assert shown.ended_by == live.Reader
  assert string.contains(shown.body, "\"turn_id\":\"" <> turn.id <> "\"")
  let start = action_log_support.mark(database)
  let refused = fn(headers) {
    let answer = read(server, turn.id, headers)
    assert #(answer.status, answer.body)
      == #(401, "{\"error\":\"unauthorized\"}")
  }
  let wrong = header("authorization", "Bearer wrong")
  refused([])
  refused(header("cookie", browser.cookie <> "x"))
  refused(wrong)
  // A good cookie does not help a wrong token.
  refused(list.append(wrong, cookie(browser)))
  sign_out(context, browser)
  refused(cookie(browser))
  let refusals =
    action_log_support.who(action_log_support.targeting(
      action_log_support.after(database, start),
      "api/events",
    ))
  assert refusals
    == list.repeat(#("token.refused", audit.Anonymous, None, audit.Denied), 5)
}

pub fn a_write_to_the_stream_needs_the_form_key_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let turn = support.claimed(context, support.fresh("s"))
  let server = live.serve(context)
  let browser = api_session_support.sign_in(context)
  let post = ["--request", "POST", ..cookie(browser)]
  assert read(server, turn.id, post).status == 403
  let with_key = list.append(post, header("x-form-key", browser.form_key))
  assert read(server, turn.id, with_key).status == 405
}

pub fn the_stream_of_somebody_else_is_absent_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let turn = support.claimed(context, support.fresh("s"))
  let #(context, ada, _) = api_session_support.company(context, "Ada")
  assert read(live.serve(context), turn.id, cookie(ada)).status == 404
}

/// The turn runs on and has nothing new, so only the session can end the
/// stream.
fn ends_after(
  context: Context,
  turn: support.Turn,
  browser: Browser,
  finish: fn() -> Nil,
) -> Nil {
  let server = live.serve(context)
  let reads = process.new_subject()
  process.spawn(fn() {
    process.send(reads, read_for(server, turn.id, cookie(browser), "15"))
  })
  // Longer than two looks at the journal: the stream is open and quiet.
  assert process.receive(reads, within: 1300) == Error(Nil)
  finish()
  let assert Ok(read) = process.receive(reads, within: 15_000)
  assert read.status == 200
  assert string.contains(read.body, turn.id)
  assert read.ended_by == live.Hub
}

pub fn an_open_stream_ends_when_the_person_signs_out_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let turn = support.claimed(context, support.fresh("s"))
  let browser = api_session_support.sign_in(context)
  use <- ends_after(context, turn, browser)
  sign_out(context, browser)
}

pub fn an_open_stream_ends_when_the_person_is_disabled_test() -> Nil {
  use database <- support.with_database
  // The right to the turn stays: only the session ends.
  let context =
    context.Context(..support.hub(database, None), is_active: fn(_) { Ok(True) })
  let #(context, ada, id) = api_session_support.company(context, "Ada")
  let name = support.fresh("s")
  let request = api_session_support.message(ada, name, "Question " <> name)
  assert api_session_support.answer(
      context,
      api_session_support.with_key(request, ada.form_key),
    ).status
    == 202
  let #(claim_key, body) =
    support.claim_until(context, "Question " <> name, 1000)
  let turn =
    support.Turn(
      id: support.text_of(body, "turn_id"),
      token: support.text_of(body, "token"),
      claim_key:,
    )
  use <- ends_after(context, turn, ada)
  let assert Ok(Nil) =
    people.disable(context.people, person_id: id, by: audit.Installation)
  Nil
}

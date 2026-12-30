import agent_loop
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/http.{Delete, Get, Post}
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import history
import hub/api_session_support as browser
import hub/context.{type Context}
import hub/history_wire
import hub/support
import models
import sessions
import wisp/simulate

const file_name = "uncopied-source.pdf"

const attachment_notice =
  "A message containing only attachments was here; no files were copied."

pub fn a_first_message_with_only_an_attachment_survives_repeat_branching_and_model_input_test() -> Nil {
  use database <- support.with_database
  let sent = process.new_subject()
  let provider =
    models.provider(fn(request) {
      process.send(sent, request.input)
      Ok(models.Answer(support.model, "{}", 100, 10, 0, 0))
    })
  let context =
    support.hub(database, Some(provider))
    |> support.in_sandbox(support.fresh("attachment-box"))
  let user = browser.sign_in(context)
  let source = source_path()
  let file = send_attachment(context, user, source)
  let #(_, opening) =
    support.claim_until(
      context,
      "[attached file " <> file <> ": " <> file_name <> ", 7 bytes]",
      1000,
    )
  let turn = support.text_of(opening, "turn_id")
  assert sessions.complete_turn(context.turns, turn, 1, "Original answer", "")
    == Ok(sessions.Completed)
  let before = read(context, user, source)
  assert string.contains(before, file)

  let first = branch(context, user, source, 1)
  let nested = branch(context, user, first, 1)
  let expected = [#(1, "", True, None)]
  assert copied(read(context, user, first)) == expected
  let snapshot = read(context, user, nested)
  assert copied(snapshot) == expected
  assert !string.contains(snapshot, file)
  assert !string.contains(snapshot, file_name)
  assert !string.contains(snapshot, turn)
  assert support.send(
      context,
      browser.ask(user, Get, nested <> "/files/" <> file),
    ).0
    == 404
  assert read(context, user, nested <> "/files") == "{\"files\":[]}"
  assert read(context, user, source) == before

  let erase =
    browser.ask(user, Delete, source <> "/content")
    |> browser.with_key(user.form_key)
  assert support.send(context, erase) == #(204, "")
  assert copied(read(context, user, first)) == expected
  assert read(context, user, nested) == snapshot
  let follow = support.fresh("continue-after-attachment")
  let #(next, events) = model_plan(context, user, nested, follow)
  assert events
    == [
      history.Said(history.User(attachment_notice)),
      history.Said(history.User(follow)),
    ]
  let messages =
    list.map(events, fn(event) {
      let assert history.Said(history.User(text)) = event
      agent_loop.user_message(text)
    })
    |> agent_loop.messages_json
  let input = "{\"messages\":" <> messages <> ",\"tools\":[]}"
  assert support.call(
      context,
      next,
      next.token,
      "model-calls",
      "model",
      support.model_body_with(support.model, input),
    ).0
    == 200
  assert process.receive(sent, within: 0) == Ok(input)
}

fn model_plan(
  context: Context,
  user: browser.Browser,
  path: String,
  follow: String,
) -> #(support.Turn, List(history.Event)) {
  send(context, user, path, follow, [])
  let #(key, claimed) = support.claim_until(context, follow, 1000)
  let next =
    support.Turn(
      support.text_of(claimed, "turn_id"),
      support.text_of(claimed, "token"),
      key,
    )
  assert support.call(context, next, next.token, "events", "opening", [
      #("events", history_wire.messages([history.User(follow)])),
    ]).0
    == 200
  let assert #(200, plan) =
    support.call(context, next, next.token, "context", "plan", [
      #("tools_bytes", json.int(2)),
    ])
  let assert Ok(events) =
    json.parse(
      plan,
      decode.at(["messages"], decode.list(history_wire.event_decoder())),
    )
  #(next, events)
}

pub fn branching_twice_preserves_literal_attachment_text_in_the_model_plan_test() -> Nil {
  use database <- support.with_database
  let context =
    support.hub(database, None)
    |> support.in_sandbox(support.fresh("attachment-box"))
  let user = browser.sign_in(context)
  let source = source_path()
  let file = upload(context, user, source)
  let literal =
    "Quote this literally:\n[attached file 0123456789abcdef0123456789abcdef: literal.txt, 10 bytes]"
  send(context, user, source, literal, [file])
  let #(_, opening) =
    support.claim_until(
      context,
      literal
        <> "\n\n[attached file "
        <> file
        <> ": "
        <> file_name
        <> ", 7 bytes]",
      1000,
    )
  let turn = support.text_of(opening, "turn_id")
  assert sessions.complete_turn(context.turns, turn, 1, "Original answer", "")
    == Ok(sessions.Completed)

  let first = branch(context, user, source, 1)
  let expected = [#(1, literal, False, None)]
  let first_read = read(context, user, first)
  assert copied(first_read) == expected
  assert !string.contains(first_read, file)
  let nested = branch(context, user, first, 1)
  let nested_read = read(context, user, nested)
  assert copied(nested_read) == expected
  assert !string.contains(nested_read, file)
  assert read(context, user, nested <> "/files") == "{\"files\":[]}"

  let follow = support.fresh("continue-with-literal")
  let #(next, plan) = model_plan(context, user, nested, follow)
  assert plan
    == [
      history.Said(history.User(literal)),
      history.Said(history.User(follow)),
    ]
  assert sessions.complete_turn(context.turns, next.id, 1, "New answer", "")
    == Ok(sessions.Completed)
}

pub fn an_attachment_only_cutoff_keeps_earlier_text_but_not_later_text_test() -> Nil {
  use database <- support.with_database
  let context =
    support.hub(database, None)
    |> support.in_sandbox(support.fresh("attachment-box"))
  let user = browser.sign_in(context)
  let source = source_path()
  send(context, user, source, "Earlier message", [])
  let file = send_attachment(context, user, source)
  send(context, user, source, "Later message", [])
  let before = read(context, user, source)
  assert string.contains(before, file)
  let destination = branch(context, user, source, 2)
  let snapshot = read(context, user, destination)
  assert copied(snapshot)
    == [#(1, "Earlier message", False, None), #(2, "", True, None)]
  assert !string.contains(snapshot, file)
  assert read(context, user, source) == before
}

fn source_path() -> String {
  "/api/v1/sessions/" <> support.fresh("branch-attachment")
}

fn read(context: Context, user: browser.Browser, path: String) -> String {
  let assert #(200, body) = support.send(context, browser.ask(user, Get, path))
  body
}

fn send_attachment(
  context: Context,
  user: browser.Browser,
  path: String,
) -> String {
  let file = upload(context, user, path)
  send(context, user, path, "", [file])
  file
}

fn upload(context: Context, user: browser.Browser, path: String) -> String {
  let request =
    browser.ask(user, Post, path <> "/files?name=" <> file_name)
    |> browser.with_key(user.form_key)
    |> simulate.bit_array_body(<<"private":utf8>>)
  let assert #(200, body) = support.send(context, request)
  support.text_of(body, "id")
}

fn send(
  context: Context,
  user: browser.Browser,
  path: String,
  text: String,
  files: List(String),
) -> Nil {
  let command =
    support.post(path <> "/messages", "", support.fresh("message"), [
      #("text", json.string(text)),
      #("files", json.array(files, json.string)),
    ])
    |> browser.with_cookie(user.cookie)
    |> browser.with_key(user.form_key)
  assert support.send(context, command).0 == 202
}

fn branch(
  context: Context,
  user: browser.Browser,
  source: String,
  sequence: Int,
) -> String {
  let request =
    support.post(source <> "/branch", "", support.fresh("branch"), [
      #("sequence", json.int(sequence)),
      #("from", json.string("user")),
    ])
    |> browser.with_cookie(user.cookie)
    |> browser.with_key(user.form_key)
  let #(status, body) = support.send(context, request)
  assert status == 201 as body
  "/api/v1/sessions/" <> support.text_of(body, "name")
}

fn copied(body: String) -> List(#(Int, String, Bool, Option(String))) {
  let message = {
    use sequence <- decode.field("sequence", decode.int)
    use text <- decode.field("text", decode.string)
    use only_attachment <- decode.optional_field(
      "copied_attachment",
      False,
      decode.bool,
    )
    use answer <- decode.field("copied_answer", decode.optional(decode.string))
    decode.success(#(sequence, text, only_attachment, answer))
  }
  let assert Ok(rows) =
    json.parse(body, decode.at(["messages"], decode.list(message)))
  rows
}

import agent_loop
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/http.{Get, Post, Put}
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import history
import hub/api_session_support as browser
import hub/context.{type Context, Context}
import hub/history_wire
import hub/support.{type Turn}
import identity
import models
import session_activity
import sessions
import wisp/simulate

fn branch(
  context: Context,
  user: browser.Browser,
  path: String,
  from: String,
  key: String,
) -> #(Int, String) {
  branch_at(context, user, path, 1, from, key)
}

fn branch_at(
  context: Context,
  user: browser.Browser,
  path: String,
  sequence: Int,
  from: String,
  key: String,
) -> #(Int, String) {
  support.post(path <> "/branch", "", key, [
    #("sequence", json.int(sequence)),
    #("from", json.string(from)),
  ])
  |> browser.with_cookie(user.cookie)
  |> browser.with_key(user.form_key)
  |> support.send(context, _)
}

fn read(context: Context, user: browser.Browser, path: String) -> String {
  let assert #(200, body) = support.send(context, browser.ask(user, Get, path))
  body
}

pub fn a_browser_can_continue_from_the_question_or_the_public_reply_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let user = browser.sign_in(context)
  let name = support.fresh("branch")
  let path = "/api/v1/sessions/" <> name
  let send = fn(key, text) {
    support.post(path <> "/messages", "", key, [#("text", json.string(text))])
    |> browser.with_cookie(user.cookie)
    |> browser.with_key(user.form_key)
    |> support.send(context, _)
  }
  assert send("opening", name).0 == 202
  let #(_, claim) = support.claim_until(context, name, 1000)
  let turn = support.text_of(claim, "turn_id")
  let assert Ok(grant) =
    identity.verify_turn_token(
      context.turn_key,
      context.clock,
      support.text_of(claim, "token"),
      turn,
    )
  assert sessions.complete_turn(
      context.turns,
      turn,
      grant.claim_number,
      "Public answer",
      "Private draft",
    )
    == Ok(sessions.Completed)
  assert send("later", "Later message").0 == 202
  let assert Ok([unseen]) = session_activity.read(database, [name])
  assert unseen.seen_mark == None
  let owned = context.conversations.of_all()
  assert branch_at(context, user, path, 100, "user", "question").0 == 404
  assert context.conversations.of_all() == owned

  let assert #(201, question) = branch(context, user, path, "user", "question")
  let assert #(201, answered) =
    branch(context, user, path, "assistant", "answer")
  assert branch(context, user, path, "user", "question") == #(201, question)
  assert branch(context, user, path, "assistant", "question").0 == 409
  let question_path = "/api/v1/sessions/" <> support.text_of(question, "name")
  let answer_path = "/api/v1/sessions/" <> support.text_of(answered, "name")
  let question = read(context, user, question_path)
  let answered = read(context, user, answer_path)
  let messages =
    decode.at(["messages"], decode.list(decode.at(["text"], decode.string)))
  assert json.parse(question, messages) == Ok([name])
  assert json.parse(answered, messages) == Ok([name])
  assert !string.contains(question, "Public answer")
  assert string.contains(answered, "Public answer")
  assert !string.contains(answered, "Private draft")
  assert !string.contains(answered, turn)
  assert session_activity.read(database, [name]) == Ok([unseen])
  let original = read(context, user, path)
  assert string.contains(original, "Later message")
  assert string.contains(original, "Private draft")

  let assert #(201, nested) =
    branch(context, user, answer_path, "user", "nested")
  let nested =
    read(context, user, "/api/v1/sessions/" <> support.text_of(nested, "name"))
  assert json.parse(nested, messages) == Ok([name])
  assert !string.contains(nested, "Public answer")
}

fn chat(name: String) -> String {
  "/api/v1/sessions/" <> name
}

fn send(
  context: Context,
  user: browser.Browser,
  path: String,
  text: String,
) -> #(Int, String) {
  support.post(path <> "/messages", "", support.fresh("message"), [
    #("text", json.string(text)),
  ])
  |> browser.with_cookie(user.cookie)
  |> browser.with_key(user.form_key)
  |> support.send(context, _)
}

fn claim(context: Context, text: String) -> Turn {
  let #(key, body) = support.claim_until(context, text, 1000)
  support.Turn(
    support.text_of(body, "turn_id"),
    support.text_of(body, "token"),
    key,
  )
}

fn events(context: Context, turn: Turn, key: String, rows: json.Json) -> Nil {
  assert support.call(context, turn, turn.token, "events", key, [
      #("events", rows),
    ]).0
    == 200
}

fn engine(
  context: Context,
  turn: Turn,
  path: String,
  fields: List(#(String, json.Json)),
) -> String {
  let assert #(200, body) =
    support.call(context, turn, turn.token, path, path, fields)
  body
}

fn fork(
  context: Context,
  user: browser.Browser,
  source: String,
  sequence: Int,
  from: String,
) -> String {
  let assert #(201, body) =
    branch_at(context, user, source, sequence, from, support.fresh("branch"))
  chat(support.text_of(body, "name"))
}

fn transcript(body: String) -> List(#(String, Option(String))) {
  let entry = {
    use text <- decode.field("text", decode.string)
    use answer <- decode.field("copied_answer", decode.optional(decode.string))
    decode.success(#(text, answer))
  }
  let assert Ok(rows) =
    json.parse(body, decode.at(["messages"], decode.list(entry)))
  rows
}

pub fn the_cut_uses_reordered_corrections_and_omits_undone_exchanges_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  let user = browser.sign_in(context)
  let path = chat(support.fresh("ordered"))
  let undone = support.fresh("undone")
  assert send(context, user, path, undone).0 == 202
  let old = claim(context, undone)
  assert sessions.complete_turn(context.turns, old.id, 1, "Old answer", "")
    == Ok(sessions.Completed)
  let undo =
    support.post(path <> "/undo", "", "undo", [])
    |> browser.with_cookie(user.cookie)
    |> browser.with_key(user.form_key)
  assert support.send(context, undo).0 == 200
  assert branch_at(context, user, path, 1, "user", "undone").0 == 404

  let question = support.fresh("ordered-opening")
  assert send(context, user, path, question).0 == 202
  let turn = claim(context, question)
  assert send(context, user, path, "First received").0 == 202
  assert send(context, user, path, "Second received").0 == 202
  let reorder =
    browser.ask(user, Put, path <> "/queue")
    |> browser.with_key(user.form_key)
    |> simulate.json_body(
      json.object([#("sequences", json.array([4, 3], json.int))]),
    )
  assert support.send(context, reorder).0 == 200
  let correction = fn(sequence, text) {
    json.object([
      #("kind", json.string("user")),
      #("sequence", json.int(sequence)),
      #("text", json.string(text)),
    ])
  }
  let polled = engine(context, turn, "steering", [])
  assert string.contains(polled, "Second received")
  events(
    context,
    turn,
    "corrected",
    json.preprocessed_array([
      correction(4, "Second received"),
      correction(3, "First received"),
    ]),
  )
  assert sessions.complete_turn(
      context.turns,
      turn.id,
      1,
      "Checked reply",
      "hidden",
    )
    == Ok(sessions.Completed)
  assert send(context, user, path, "Next opening").0 == 202
  let source = read(context, user, path)
  let anchor = decode.optional_field("answer_at", 0, decode.int, decode.success)
  assert json.parse(source, decode.at(["messages"], decode.list(anchor)))
    == Ok([0, 3, 0, 0, 0])
  let opening = fork(context, user, path, 2, "user")
  let correction = fork(context, user, path, 4, "user")
  let reply = fork(context, user, path, 2, "assistant")
  assert transcript(read(context, user, opening)) == [#(question, None)]
  assert transcript(read(context, user, correction))
    == [#(question, None), #("Second received", None)]
  assert transcript(read(context, user, reply))
    == [
      #(question, None),
      #("Second received", None),
      #("First received", Some("Checked reply")),
    ]
}

pub fn a_new_reply_uses_only_public_prefix_even_while_a_source_call_is_open_test() -> Nil {
  use database <- support.with_database
  let sent = process.new_subject()
  let provider =
    models.provider(fn(request) {
      process.send(sent, request.input)
      Ok(models.Answer(
        support.model,
        "{\"content\":\"New answer\",\"tool_calls\":[]}",
        100,
        10,
        0,
        0,
      ))
    })
  let base = support.hub(database, Some(provider))
  let context = Context(..base, quota: support.fresh("branch-cost"))
  support.drain(context)
  let user = browser.sign_in(context)
  let source = chat(support.fresh("pending"))
  let question = support.fresh("public")
  assert send(context, user, source, question).0 == 202
  let turn = claim(context, question)
  events(
    context,
    turn,
    "opening",
    history_wire.messages([history.User(question)]),
  )
  let early = fork(context, user, source, 1, "user")
  assert transcript(read(context, user, early)) == [#(question, None)]
  let pending =
    history.ToolCall("unstarted", "shell", "{\"command\":\"private argument\"}")
  let assert #(200, _) =
    support.call(
      context,
      turn,
      turn.token,
      "model-calls",
      "model-1",
      support.model_body(support.model),
    )
  let assert Ok(_) = process.receive(sent, within: 0)
  events(
    context,
    turn,
    "tool",
    history_wire.messages([
      history.ModelReply("stream draft", "private reasoning", [pending]),
    ]),
  )
  assert send(context, user, source, "Queued correction").0 == 202
  let before = read(context, user, source)
  let spent = decode.at(["cost", "settled_micro"], decode.int)
  let assert Ok(amount) = json.parse(before, spent)
  assert amount > 0
  let journal = engine(context, turn, "history", [])
  assert string.contains(journal, "unstarted")
  assert branch(context, user, source, "assistant", "unfinished").0 == 404

  let destination = fork(context, user, source, 2, "user")
  let copied = read(context, user, destination)
  assert transcript(copied) == [#(question, None), #("Queued correction", None)]
  assert json.parse(copied, spent) == Ok(0)
  assert transcript(read(context, user, early)) == [#(question, None)]
  assert read(context, user, source) == before
  assert engine(context, turn, "history", []) == journal

  let follow = "Continue differently"
  assert send(context, user, destination, follow).0 == 202
  let next = claim(context, follow)
  events(
    context,
    next,
    "opening",
    history_wire.messages([history.User(follow)]),
  )
  let expected = [question, "Queued correction", follow]
  let plan = engine(context, next, "context", [#("tools_bytes", json.int(2))])
  let messages =
    decode.at(["messages"], decode.list(history_wire.event_decoder()))
  let assert Ok(actual) = json.parse(plan, messages)
  assert actual
    == list.map(expected, fn(text) { history.Said(history.User(text)) })
  let input =
    agent_loop.messages_json(
      list.map(actual, fn(event) {
        let assert history.Said(history.User(text)) = event
        agent_loop.user_message(text)
      }),
    )
  let input = "{\"messages\":" <> input <> ",\"tools\":[]}"
  let assert #(200, _) =
    support.call(
      context,
      next,
      next.token,
      "model-calls",
      "model-1",
      support.model_body_with(support.model, input),
    )
  assert process.receive(sent, within: 0) == Ok(input)
  let stop =
    browser.ask(user, Post, destination <> "/turns/" <> next.id <> "/stop")
    |> browser.with_key(user.form_key)
  assert support.send(context, stop).0 == 200
  let _ = engine(context, next, "stopped", [])
  assert engine(context, turn, "history", []) == journal
  assert read(context, user, source) == before
}

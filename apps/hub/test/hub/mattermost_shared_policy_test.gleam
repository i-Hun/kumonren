//// Failures and model selection for turns started in shared Mattermost threads.

import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/string
import history
import hub/context.{type Context, Context}
import hub/history_wire
import hub/mattermost/poller
import hub/mattermost_shared_support.{type Shared} as chat
import hub/mattermost_support.{type Person}
import hub/model_setting
import hub/model_setting_test
import hub/support.{type Turn}
import mattermost_rooms as rooms
import models
import sessions
import task_models

const neutral =
  "I cannot answer you here. Open Kumonren in your browser to see why."

fn mention(shared: Shared, person: Person) -> #(rooms.Post, Turn, String) {
  let marker = support.fresh("question")
  let post = chat.post(person, "", "@kumonren " <> marker)
  chat.pass(shared, [post])
  let #(turn, _) = chat.claim(shared, marker)
  #(post, turn, marker)
}

pub fn a_shared_turn_failure_does_not_reveal_its_code_test() -> Nil {
  use shared <- chat.shared
  let person = chat.person(shared, True)
  list.each(["budget_exhausted", "person_not_active"], fn(code) {
    let #(post, turn, _) = mention(shared, person)
    let assert Ok(_) =
      sessions.fail_turn(
        shared.hub.context.turns,
        turn_id: turn.id,
        claim_number: 1,
        code:,
      )
    chat.pass(shared, [post])
    assert chat.sent(shared)
      == [#(rooms.address(shared.room.id, post.id), neutral)]
  })
}

pub fn a_shared_message_refusal_does_not_reveal_the_reason_test() -> Nil {
  use shared <- chat.shared
  let person = chat.person(shared, True)
  let post = chat.post(person, "", "@kumonren hello")
  let context = chat.context(shared, [post])
  poller.pass(
    Context(..context, accept_with_choice: fn(_, _, _, _, _) {
      Error(sessions.ModelUnavailable)
    }),
  )
  assert chat.sent(shared)
    == [#(rooms.address(shared.room.id, post.id), neutral)]
}

fn record(context: Context, turn: Turn, text: String) -> Nil {
  let assert #(200, _) =
    support.call(context, turn, turn.token, "events", support.fresh("row"), [
      #(
        "events",
        history_wire.messages([history.System("Rules"), history.User(text)]),
      ),
    ])
  Nil
}

pub fn only_the_current_shared_claim_can_read_its_journal_test() -> Nil {
  use shared <- chat.shared
  let person = chat.person(shared, True)
  let context = shared.hub.context
  let #(_, turn, question) = mention(shared, person)
  record(context, turn, question)

  let expected =
    json.object([
      #(
        "entries",
        history_wire.messages([history.System("Rules"), history.User(question)]),
      ),
    ])
    |> json.to_string
  let read = fn(at, token, key) {
    support.call(context, at, token, "history", key, [])
  }
  assert read(turn, turn.token, "?")
    == #(422, "{\"error\":\"invalid_idempotency_key\"}")
  let #(_, other, _) = mention(shared, person)
  assert read(other, turn.token, "journal")
    == #(403, "{\"error\":\"other_turn\"}")
  list.each(["list-results", "tool-calls"], fn(action) {
    assert support.call(context, turn, turn.token, action, "journal", [])
      == #(403, "{\"error\":\"tool_denied\"}")
  })
  assert read(turn, turn.token, "journal") == #(200, expected)

  assert support.call(context, turn, turn.token, "release", "release", []).0
    == 200
  let #(next, _) = chat.claim(shared, question)
  assert next.id == turn.id
  assert read(turn, turn.token, "journal")
    == #(409, "{\"error\":\"claim_lost\"}")
  assert read(next, next.token, "journal") == #(200, expected)
}

pub fn a_shared_conversation_compacts_with_the_installation_model_test() -> Nil {
  use shared <- chat.shared
  let person = chat.person(shared, True)
  let calls = process.new_subject()
  let provider = fn(name) {
    models.provider(fn(request) {
      process.send(calls, #(name, request.input))
      Ok(models.Answer(
        name,
        "{\"content\":\"Blue\",\"tool_calls\":[]}",
        100,
        10,
        0,
        0,
      ))
    })
  }
  let assert Ok(config) = model_setting_test.fast([])
  let assert [local] = config.additional_models
  let context =
    Context(
      ..shared.hub.context,
      input_tokens: 8000,
      provider: Some(provider(support.model)),
      additional_models: [
        model_setting.Model(..local, provider: provider("local")),
      ],
    )
  let assert Ok(_) =
    task_models.configure_purpose(
      context.database,
      "person/" <> person.id,
      "compaction",
      Some("local"),
      support.fresh("setting"),
    )
  let #(post, first, question) = mention(shared, person)
  record(context, first, question)
  let answer =
    json.object([#("text", json.string(string.repeat("blue ", 1100)))])
  assert support.call(context, first, first.token, "finish", "finish", [
      #("answer", json.string(json.to_string(answer))),
      #("private_draft", json.string("")),
    ]).0
    == 200
  let session = chat.session(shared, person, post.id)
  let marker = support.fresh("followup")
  let next = marker <> string.repeat(" why", 850)
  let assert Ok(_) =
    context.accept_message(session, support.fresh("key"), next, person.id)
  let #(turn, _) = chat.claim(shared, marker)
  record(context, turn, next)
  let assert #(200, plan) =
    support.call(context, turn, turn.token, "context", "prepare", [
      #("tools_bytes", json.int(100)),
    ])
  assert support.text_of(plan, "state") == "summarize"
  assert support.call(
      context,
      turn,
      turn.token,
      "model-calls",
      "summary--1-100",
      [
        #("model", json.string(support.model)),
        #("tools_bytes", json.int(100)),
      ],
    ).0
    == 200
  let assert Ok(#(name, input)) = process.receive(calls, 0)
  assert name == support.model
  assert string.contains(input, "blue ")
}

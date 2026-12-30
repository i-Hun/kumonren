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
import hub/replay
import hub/replay/run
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

fn opening(
  profile: String,
  reports: List(String),
  tools: List(json.Json),
) -> List(#(String, json.Json)) {
  [
    #("kind", json.string("opening")),
    #("model", json.string(support.model)),
    #("profile", json.string(profile)),
    #("reports", json.array(reports, json.string)),
    #("tools", json.preprocessed_array(tools)),
    #("request_limit", json.int(3)),
    #("context_window", json.int(0)),
    #("max_output_tokens", json.int(0)),
  ]
}

fn opening_tool(name: String, exclusive: Bool) -> json.Json {
  json.object([
    #("name", json.string(name)),
    #("description", json.string("Create a card")),
    #("parameters", json.string("{\"type\":\"object\"}")),
    #("exclusive", json.bool(exclusive)),
  ])
}

fn write_opening(
  context: Context,
  turn: Turn,
  question: String,
  fields: List(#(String, json.Json)),
) -> #(Int, String) {
  support.call(context, turn, turn.token, "events", "journal-0", [
    #(
      "events",
      history_wire.messages([history.System("Rules"), history.User(question)]),
    ),
    #("replay", json.object(fields)),
  ])
}

fn replays_the_shared_opening(member: Bool, tools: List(json.Json)) -> Nil {
  use shared <- chat.shared
  let person = chat.person(shared, member)
  let #(_, turn, question) = mention(shared, person)
  let context = shared.hub.context
  assert write_opening(context, turn, question, opening("personal", [], tools))
    == #(200, "{\"state\":\"recorded\"}")

  let assert Ok([batch]) =
    history.read_batches(context.database, turn_id: turn.id)
  let assert "v1:" <> stored = batch.replay
  assert support.text_of(stored, "profile") == "shared"
  assert replay.check(turn.id, [batch], [], sessions.Stopped)
    == Ok(run.Interrupted(2))
}

pub fn a_shared_opening_without_tools_is_saved_and_replayable_test() -> Nil {
  replays_the_shared_opening(False, [])
}

pub fn a_shared_opening_with_the_granted_card_tool_is_saved_and_replayable_test() -> Nil {
  replays_the_shared_opening(True, [opening_tool("create_card", True)])
}

pub fn a_shared_opening_cannot_claim_other_profiles_reports_or_tools_test() -> Nil {
  use shared <- chat.shared
  let #(_, with_card, question) = mention(shared, chat.person(shared, True))
  let #(_, without_card, other) = mention(shared, chat.person(shared, False))
  let context = shared.hub.context
  let card = opening_tool("create_card", True)
  let valid = opening("personal", [], [card])
  list.each(
    [
      opening("shared", [], [card]),
      opening("compare_reports", ["a", "b"], [card]),
      opening("personal", ["a", "b"], [card]),
      opening("personal", [], []),
      opening("personal", [], [opening_tool("wiki_read", True)]),
      opening("personal", [], [card, opening_tool("wiki_read", True)]),
      opening("personal", [], [card, card]),
      opening("personal", [], [opening_tool("create_card", False)]),
      [#("tool_search", json.string("v1")), ..valid],
      [#("extra", json.string("untrusted")), ..valid],
      list.filter(valid, fn(field) { field.0 != "model" }),
    ],
    fn(fields) {
      assert write_opening(context, with_card, question, fields)
        == #(422, "{\"error\":\"invalid_body\"}")
    },
  )
  assert write_opening(context, without_card, other, valid)
    == #(422, "{\"error\":\"invalid_body\"}")
  list.each([with_card, without_card], fn(turn) {
    assert support.call(context, turn, turn.token, "history", "journal", [])
      == #(200, "{\"entries\":[]}")
  })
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

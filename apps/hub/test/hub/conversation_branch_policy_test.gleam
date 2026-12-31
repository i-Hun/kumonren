//// Public branch requests cannot change who the conversation works for.

import delegation
import gleam/http
import gleam/http/request as gleam_request
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/time/timestamp
import hub/agent_support
import hub/api_session_support.{type Browser} as browser
import hub/context.{type Context, Context}
import hub/delegation_support
import hub/key_support
import hub/message_intake
import hub/outside
import hub/person_calls
import hub/send_support
import hub/support
import hub/team_board_support as team
import hub/unasked
import mattermost_rooms
import people
import rights
import session_imports
import session_machines
import sessions
import wisp.{type Request}

fn branch(path: String, key: String, from: String) -> Request {
  support.post(path <> "/branch", support.access_token, key, [
    #("sequence", json.int(1)),
    #("from", json.string(from)),
  ])
}

pub fn only_a_first_party_browser_with_its_form_key_can_branch_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let path = "/api/v1/sessions/" <> support.fresh("branch")
  let request = branch(path, "branch", "user")
  assert support.send(context, request).0 == 403
  let session = browser.sign_in(context)
  assert support.send(context, browser.with_cookie(request, session.cookie)).0
    == 403
  let key = key_support.key(context, people.local_user.id)
  let program =
    gleam_request.set_header(request, "authorization", "Bearer " <> key.secret)
  assert support.send(context, program).0 == 401
}

pub fn team_branch_replay_requires_the_original_member_to_still_belong_test() -> Nil {
  use world <- team.with_world
  let context = world.context
  let name = support.fresh("branch")
  let path = "/api/v1/teams/" <> world.team <> "/sessions/" <> name
  let session = browser.sign_in(context)
  let message =
    support.post(path <> "/messages", "", "opening", [
      #("text", json.string("Keep this")),
      #("model", json.string(context.model)),
    ])
  let assert #(202, _) = support.send(context, signed(session, message))
  let request = branch(path, "branch", "user") |> signed(session, _)
  let assert #(201, created) = support.send(context, request)
  assert support.send(context, request) == #(201, created)
  let changed =
    support.post(path <> "/branch", "", "branch", [
      #("sequence", json.int(2)),
      #("from", json.string("user")),
    ])
    |> signed(session, _)
  assert support.send(context, changed)
    == key_support.problem("idempotency_key_reused", 409)
  let destination = support.text_of(created, "name")
  assert support.send(
      context,
      browser.ask(
        session,
        http.Get,
        "/api/v1/teams/" <> world.team <> "/sessions/" <> destination,
      ),
    ).0
    == 200
  let #(other, bystander, member) = browser.company(context, "Other")
  let assert Ok(_) =
    rights.change_role(
      rights.postgres(world.database),
      scope: "team/" <> world.team,
      member:,
      role: Some(rights.Member),
      seen: 0,
      person: world.admin,
    )
  let attempt =
    branch(path, "branch", "user")
    |> browser.with_cookie(bystander.cookie)
    |> browser.with_key(bystander.form_key)
  assert support.send(other, attempt).0 == 404
  team.leave(world, people.local_user.id)
  assert support.send(context, request).0 == 404
}

pub fn a_legacy_session_cannot_acquire_ownership_by_branching_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let name = support.fresh("legacy")
  let assert Ok(_) =
    sessions.accept_message(
      sessions.postgres(database),
      session_id: name,
      request_key: "opening",
      text: "Legacy text",
      sandbox_name: people.local_user.id,
    )
  let assert Ok(_) =
    sessions.bind_model(database, session_id: name, model: context.model)
  let session = browser.sign_in(context)
  let path = "/api/v1/sessions/" <> name
  let request =
    branch(path, "branch", "user")
    |> browser.with_cookie(session.cookie)
    |> browser.with_key(session.form_key)
  assert support.send(context, request)
    == key_support.problem("branch_unavailable", 409)
}

fn signed(session: Browser, request: Request) -> Request {
  request
  |> browser.with_cookie(session.cookie)
  |> browser.with_key(session.form_key)
}

fn opened(context: Context) -> #(String, Browser) {
  let name = support.fresh("source")
  let session = browser.sign_in(context)
  let path = "/api/v1/sessions/" <> name <> "/messages"
  let message =
    support.post(path, "", "opening", [
      #("text", json.string("Keep " <> name)),
      #("model", json.string(context.model)),
    ])
  let assert #(202, _) = support.send(context, signed(session, message))
  #(name, session)
}

fn attempt(context: Context, name: String, session: Browser) -> #(Int, String) {
  let path = "/api/v1/sessions/" <> name
  support.send(context, signed(session, branch(path, "branch", "user")))
}

pub fn a_browser_owner_cannot_escape_a_program_key_by_branching_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let key = key_support.key(context, people.local_user.id)
  let name = support.fresh("keyed")
  let assert #(202, _) = key_support.say(context, key, name, "opening")
  let session = browser.sign_in(context)
  assert attempt(context, key_support.full(key, name), session)
    == key_support.problem("branch_unavailable", 409)
}

pub fn a_linked_machine_choice_cannot_become_branch_authority_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let #(name, session) = opened(context)
  let assert Ok(#(machine, _)) =
    session_machines.register(database, people.local_user.id, "")
  let assert Ok(Nil) =
    session_machines.select(database, people.local_user.id, name, machine)
  assert attempt(context, name, session)
    == key_support.problem("branch_unavailable", 409)
}

pub fn a_shared_thread_cannot_become_a_private_branch_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let #(name, session) = opened(context)
  let assert Ok(_) =
    mattermost_rooms.thread(
      database,
      support.fresh("room"),
      support.fresh("root"),
      people.local_user.id,
      name,
    )
  assert attempt(context, name, session)
    == key_support.problem("branch_unavailable", 409)
}

pub fn an_executor_cannot_become_an_ordinary_chat_by_branching_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let #(name, session) = opened(context)
  let assert Ok(_) =
    delegation.add(
      database,
      delegation.New(
        lead_turn_id: support.fresh("lead"),
        call_id: "split",
        background: False,
        lead_session_id: support.fresh("lead-session"),
        person: people.local_user.id,
        team: "",
        digest: "same-work",
        lead_agent: "",
        lead_model: context.model,
        wait_seconds: 600,
      ),
      [delegation.Part(0, support.fresh("task"), name, "Work", "Do work", "")],
    )
  assert attempt(context, name, session)
    == key_support.problem("branch_unavailable", 409)
}

pub fn a_conversation_with_an_imported_exchange_cannot_branch_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let #(name, session) = opened(context)
  let assert Ok(_) =
    session_imports.exchange(
      database,
      session_id: name,
      id: support.fresh("exchange"),
      text: "Imported",
      answer: "{\"text\":\"Imported answer\"}",
      sandbox_name: people.local_user.id,
      at: timestamp.system_time(),
    )
  assert attempt(context, name, session)
    == key_support.problem("branch_unavailable", 409)
}

pub fn the_branch_uses_the_same_written_agent_and_model_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let name = support.fresh("source")
  let scope = "personal/" <> people.local_user.id
  let agent = support.fresh("agent")
  let selection = scope <> "/" <> agent
  agent_support.publish(
    database,
    scope,
    agent,
    1,
    "",
    "Only answer in plain text.",
  )
  let session = browser.sign_in(context)
  let path = "/api/v1/sessions/" <> name <> "/messages"
  let opening =
    support.post(path, "", "opening", [
      #("text", json.string("Keep this")),
      #("model", json.string(context.model)),
      #("agent", json.string(selection)),
    ])
  let assert #(202, _) = support.send(context, signed(session, opening))
  let assert #(201, branch) = attempt(context, name, session)
  let destination = support.text_of(branch, "name")
  let assert #(200, body) = support.read(context, destination)
  assert support.text_of(body, "agent") == selection
  assert support.text_of(body, "model") == context.model
}

pub fn a_removed_model_is_not_replaced_when_branching_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let #(name, session) = opened(context)
  let changed = Context(..context, model: "replacement", additional_models: [])
  assert attempt(changed, name, session)
    == key_support.problem("branch_unavailable", 409)
}

pub fn a_conversation_with_automated_input_cannot_branch_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let #(name, session) = opened(context)
  let assert Ok(_) =
    context.accept_with_choice(
      name,
      "automated",
      "Automated input",
      people.local_user.id,
      message_intake.Automation(message_intake.Operator),
    )
  assert attempt(context, name, session)
    == key_support.problem("branch_unavailable", 409)
}

pub fn a_comparison_installation_does_not_branch_even_an_owned_chat_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let #(name, session) = opened(context)
  assert attempt(support.comparing(context), name, session)
    == key_support.problem("branch_unavailable", 409)
}

pub fn changing_installation_does_not_let_a_historical_comparison_branch_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let comparing = support.comparing(context)
  let #(name, session) = opened(comparing)
  let #(claim_key, body) = support.claim_until(comparing, "Keep " <> name, 1000)
  let turn =
    support.Turn(
      support.text_of(body, "turn_id"),
      support.text_of(body, "token"),
      claim_key,
    )
  let assert #(200, _) =
    support.call(comparing, turn, turn.token, "finish", "finish", [
      #("answer", json.string("{\"deltas\":[]}")),
      #("private_draft", json.string("")),
    ])
  assert attempt(context, name, session)
    == key_support.problem("branch_unavailable", 409)
}

fn set_mode(
  context: Context,
  user: Browser,
  name: String,
  mode: String,
) -> Int {
  let path = "/api/v1/sessions/" <> name <> "/autonomy"
  let request =
    support.post(path, "", mode, [#("mode", json.string(mode))])
    |> gleam_request.set_method(http.Put)
  support.send(context, signed(user, request)).0
}

pub fn a_conversations_ask_about_all_rule_survives_the_branch_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let #(name, session) = opened(context)
  assert set_mode(context, session, name, "ask") == 204
  let assert #(201, created) = attempt(context, name, session)
  let destination = support.text_of(created, "name")
  let get =
    browser.ask(
      session,
      http.Get,
      "/api/v1/sessions/" <> destination <> "/autonomy",
    )
  let assert #(200, rules) = support.send(context, get)
  assert support.text_of(rules, "mode") == "ask"
}

pub fn copied_history_requires_fresh_confirmation_under_careful_policy_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let #(name, session) = opened(context)
  assert set_mode(context, session, name, "limited") == 204
  let #(turn, _) = agent_support.claimed(context, "Keep " <> name)
  delegation_support.finish(context, turn, "Public reply")
  let decision = fn(id) {
    let assert Ok(governed) = person_calls.of(context, id)
    #(
      outside.reached(context, id),
      outside.for_skill(database, id),
      unasked.way(context, id, governed, settled: False),
    )
  }
  assert decision(name) == #(Ok(False), Ok(False), Ok(unasked.AtOnce(False)))

  use from <- list.each(["user", "assistant"])
  let copy = fn(source) {
    let request = branch("/api/v1/sessions/" <> source, from, from)
    let assert #(201, created) = support.send(context, signed(session, request))
    support.text_of(created, "name")
  }
  let direct = copy(name)
  let expected = #(Ok(True), Ok(True), Ok(unasked.AskFirst))
  assert decision(direct) == expected
  assert decision(copy(direct)) == expected
}

pub fn a_pending_approval_stays_only_in_its_original_conversation_test() -> Nil {
  use hub <- send_support.hub(Ok("delivered"))
  let #(name, session) = opened(hub.context)
  let #(claim_key, body) =
    support.claim_until(hub.context, "Keep " <> name, 1000)
  let turn =
    support.Turn(
      support.text_of(body, "turn_id"),
      support.text_of(body, "token"),
      claim_key,
    )
  assert send_support.send(hub.context, turn, "c1", send_support.arguments)
    == send_support.waiting
  let assert #(200, _) = send_support.wait(hub.context, turn)
  let assert [card] = send_support.cards(hub.context, name)
  let assert #(201, created) = attempt(hub.context, name, session)
  let destination = support.text_of(created, "name")
  assert send_support.cards(hub.context, destination) == []
  let answer =
    send_support.answer_request(destination, turn.id, card, "approve")
  assert support.send(hub.context, signed(session, answer)).0 == 404
  assert send_support.cards(hub.context, name) == [card]
}

//// What a program with a key of a person can do, and what it cannot.

import api_keys
import audit
import gleam/http.{Delete, Get, Post}
import gleam/http/response
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/action_log_support
import hub/agent_support
import hub/api_caller
import hub/claimed_meter
import hub/company_people
import hub/context.{type Context}
import hub/key_support
import hub/live
import hub/public_api
import hub/router
import hub/send_support
import hub/support
import hub/turn_events/stream
import people.{type Person}
import rights
import wisp.{type Response}
import wisp/simulate

/// A person of a company, whose browser is open.
fn with_ann(run: fn(Context, Person) -> Nil) -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  run(context, company_people.someone(database, "Ann"))
}

pub fn a_program_asks_in_conversations_of_its_key_test() -> Nil {
  use context, ann <- with_ann
  let start = action_log_support.mark(context.database)
  let key = key_support.key(context, ann.id)
  let turn = key_support.asked(context, key, "orders")
  let #(status, shown) = key_support.read(context, key, "sessions/orders")
  assert status == 200
  assert support.text_of(shown, "session_id") == key_support.full(key, "orders")
  assert string.contains(shown, turn.id)

  // It is a conversation of Ann, and the key pays with her.
  let session = key_support.session(context, key, ann.id, "orders")
  assert claimed_meter.payers(context.database, session)
    == Ok(["key/" <> key.id, "person/" <> ann.id])
  let asked =
    action_log_support.after(context.database, start)
    |> action_log_support.named("key.asked")
  let assert [entry] = asked
  assert entry.action.actor == audit.Person(ann.id)
  assert entry.action.target == "session/" <> session

  let path = "sessions/orders/turns/" <> turn.id <> "/stop"
  assert support.send(context, key_support.request(key, Post, path))
    == #(200, "{\"state\":\"stopping\"}")
}

pub fn a_program_finds_no_other_conversation_test() -> Nil {
  use context, ann <- with_ann
  let key = key_support.key(context, ann.id)
  let other = key_support.key(context, ann.id)
  let turn = key_support.asked(context, other, "orders")
  let assert Ok(_) =
    context.conversations.open(ann.id, "private", support.fresh("s"))
  let unknown = key_support.problem("unknown_session", 404)
  assert key_support.read(context, key, "sessions/orders") == unknown
  assert key_support.read(context, key, "sessions/private") == unknown
  // Its own prefix goes in front of whatever it names.
  assert key_support.read(
      context,
      key,
      "sessions/" <> key_support.full(other, "orders"),
    )
    == unknown
  let stop =
    key_support.request(
      key,
      Post,
      "sessions/orders/turns/" <> turn.id <> "/stop",
    )
  assert support.send(context, stop) == unknown
  assert key_support.read(context, key, "teams/ops/sessions/orders") == unknown
}

/// A new route is closed to programs until it says otherwise.
pub fn a_program_reaches_nothing_but_conversations_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  // There are more routes than one owner can request in a minute.
  use routes <- list.each(list.sized_chunk(
    public_api.routes(),
    api_keys.minute_limit,
  ))
  let owner = company_people.someone(database, "Ann")
  let key = key_support.key(context, owner.id)
  let refused = key_support.problem("not_for_keys", 401)
  use route <- list.each(routes)
  let path =
    list.map(route.path, fn(segment) {
      case segment {
        "{team}" -> "ops"
        "{" <> _ -> "x"
        _ -> segment
      }
    })
    |> string.join("/")
  let answer = fn() {
    support.send(context, key_support.request(key, route.method, path))
  }
  case route.run {
    public_api.Answer(_) | public_api.AboutCaller(_) -> {
      assert answer() == refused as path
    }
    public_api.ForPrograms(_)
    | public_api.WithoutSession(_)
    | public_api.Stream(_) -> Nil
  }
}

pub fn a_program_cannot_answer_for_the_person_test() -> Nil {
  use hub <- send_support.hub(Ok("delivered"))
  let context = hub.context
  support.drain(context)
  let local = people.local_user.id
  let key = key_support.key(context, local)
  let turn = key_support.asked(context, key, "orders")
  assert send_support.send(context, turn, "c1", send_support.arguments)
    == send_support.waiting
  assert send_support.wait(context, turn).0 == 200
  let session = key_support.full(key, "orders")
  let assert [card] = send_support.cards(context, session)
  let answer = fn(token, name) {
    let path =
      "/api/v1/sessions/"
      <> name
      <> "/turns/"
      <> turn.id
      <> "/approvals/"
      <> card.id
    support.send(
      context,
      support.post(path, token, "a", [
        #("decision", json.string("approve")),
        #("action_digest", json.string(card.digest)),
      ]),
    )
  }
  assert answer(key.secret, "orders")
    == key_support.problem("not_for_keys", 401)
  assert send_support.received(hub.sends) == []
  // The owner finds the card under the name of the conversation.
  assert answer(support.access_token, session).0 == 200
  key_support.revoke(context, key)
}

pub fn the_agent_of_a_key_answers_test() -> Nil {
  use context, ann <- with_ann
  let agent = support.fresh("a")
  agent_support.publish(context.database, "company", agent, 1, "", "Help.")
  let key =
    key_support.key_for(
      context,
      ann.id,
      team: None,
      agent: Some("company/" <> agent),
      seconds: 3600,
    )
  assert key_support.say(context, key, "orders", "r-1").0 == 202
  let shown = key_support.read(context, key, "sessions/orders").1
  assert string.contains(shown, "\"company/" <> agent <> "\"")
  let path = "/api/v1/sessions/orders/messages"
  let other =
    support.post(path, key.secret, "r-2", [
      #("text", json.string("Hello")),
      #("agent", json.string("company/another")),
    ])
  let refused = key_support.problem("other_agent", 409)
  assert support.send(context, other) == refused
  // A key that names no agent leaves no choice either.
  let plain = key_support.key(context, ann.id)
  let choosing =
    support.post(path, plain.secret, "r-1", [
      #("text", json.string("Hello")),
      #("agent", json.string("company/" <> agent)),
    ])
  assert support.send(context, choosing) == refused
}

pub fn a_key_for_a_team_asks_its_agent_while_the_owner_is_a_member_test() -> Nil {
  use plain, ann <- with_ann
  let context = support.with_sandboxes(plain)
  use admin <- company_people.with_administrator(context.database)
  let team = company_people.team_of(context.database, admin, ann.id)
  let key =
    key_support.key_for(
      context,
      ann.id,
      team: Some(team),
      agent: None,
      seconds: 3600,
    )
  let root = "/api/v1/teams/" <> team <> "/sessions/orders"
  let ask = fn(text) {
    let body = [#("text", json.string(text))]
    support.send(
      context,
      support.post(root <> "/messages", key.secret, text, body),
    )
  }
  assert ask("r-1").0 == 202
  // The person's own agent is not in its reach.
  let unknown = key_support.problem("unknown_session", 404)
  assert key_support.say(context, key, "orders", "r-1") == unknown
  let assert Ok(Nil) =
    rights.remove_person(
      rights.postgres(context.database),
      member: ann.id,
      by: "installation",
    )
  assert ask("r-2") == unknown
}

pub fn a_program_follows_only_its_own_turns_test() -> Nil {
  use context, ann <- with_ann
  let key = key_support.key(context, ann.id)
  let other = key_support.key(context, ann.id)
  let turn = key_support.asked(context, key, "orders")
  let server = live.serve(context)
  assert live.read(server, turn.id, key.secret, None, 2).status == 200
  assert live.read(server, turn.id, other.secret, None, 2).status == 404

  let program =
    api_caller.Program(
      person: ann,
      key: api_keys.Key(
        id: key.id,
        owner: api_keys.Person(ann.id),
        name: "Nightly report",
        team: None,
        agent: None,
      ),
    )
  let session = key_support.session(context, key, ann.id, "orders")
  let assert stream.Send(..) =
    stream.next(context, program, session, turn.id, 0)
  key_support.revoke(context, key)
  assert stream.next(context, program, session, turn.id, 0) == stream.Stop
  assert live.read(server, turn.id, key.secret, None, 2).status == 401
}

pub fn a_program_that_asks_too_fast_has_to_wait_test() -> Nil {
  use context, ann <- with_ann
  let key = key_support.key(context, ann.id)
  // The minute of the clock may change once on the way.
  let refused = first_refusal(context, key, 2 * api_keys.minute_limit + 1)
  assert response.get_header(refused, "retry-after") == Ok("60")
  assert simulate.read_body(refused) == "{\"error\":\"too_many_requests\"}"
}

fn first_refusal(
  context: Context,
  key: api_keys.Created,
  left: Int,
) -> Response {
  assert left > 0 as "never refused"
  let answer = router.handle(key_support.request(key, Delete, "me"), context)
  case answer.status {
    429 -> answer
    _ -> first_refusal(context, key, left - 1)
  }
}

pub fn the_secret_of_a_key_gets_into_no_log_test() -> Nil {
  use context, _ <- with_ann
  let start = action_log_support.mark(context.database)
  let name = support.fresh("canary")
  let request = fn(key) {
    support.post("/api/v1/keys", support.access_token, key, [
      #("name", json.string(name)),
      #("days", json.int(1)),
      #("limit_micro", json.int(5000)),
    ])
  }
  let #(status, body) = support.send(context, request(support.fresh("k")))
  assert status == 200 as body
  let #(id, secret) = #(
    support.text_of(body, "id"),
    support.text_of(body, "secret"),
  )
  let entries = action_log_support.after(context.database, start)
  let assert [entry] = action_log_support.targeting(entries, "key/" <> id)
  assert entry.action.name == "key.created"
  let log = string.inspect(entries)
  assert !string.contains(log, secret)
  assert !string.contains(log, name)
  let listed =
    support.send(
      context,
      simulate.request(Get, "/api/v1/keys")
        |> simulate.header("authorization", "Bearer " <> support.access_token),
    )
  assert string.contains(listed.1, id)
  assert string.contains(listed.1, "\"limit_micro\":5000")
  assert !string.contains(listed.1, secret)
  let assert Ok(Some(_)) = api_keys.revoke(context.database, key_id: id)
  Nil
}

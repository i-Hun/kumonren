//// What a key may do, and what stops it.

import api_keys
import gleam/erlang/process
import gleam/http.{Delete, Get, Post}
import gleam/http/request.{type Request}
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/access
import hub/company_people
import hub/context.{type Context, Context}
import hub/key_limits
import hub/key_support
import hub/keys_api
import hub/meter
import hub/operator
import hub/support
import people.{type Person}
import pog
import rights
import wisp
import wisp/simulate

fn message(secret: String, path: String) -> Request(wisp.Connection) {
  support.post(path <> "/messages", secret, "r-1", [
    #("text", json.string("Hello")),
  ])
}

pub fn a_key_works_like_its_owner_and_is_shown_once_test() -> Nil {
  use db <- support.with_database
  let context = support.hub(db, None)
  let #(secret, id) = key_support.of_local_user(context, "write")
  assert string.starts_with(secret, api_keys.prefix)
  let listed =
    support.send(
      context,
      key_support.ask(support.access_token, Get, "/api/v1/keys"),
    )
  assert string.contains(listed.1, id)
  assert !string.contains(listed.1, secret)
  let path = "/api/v1/sessions/" <> support.fresh("s")
  let assert #(202, _) = support.send(context, message(secret, path))
  let assert #(200, _) =
    support.send(context, key_support.ask(secret, Get, path))
  // A key manages no keys.
  let assert #(403, body) =
    support.send(context, key_support.ask(secret, Get, "/api/v1/keys"))
  assert string.contains(body, "key_scope")
  let assert #(403, _) =
    support.send(
      context,
      key_support.ask(secret, Delete, "/api/v1/keys/" <> id),
    )
  // Nor does it answer a card for a person.
  let assert #(403, _) =
    support.send(
      context,
      key_support.ask(secret, Post, path <> "/turns/t/approvals/a"),
    )
  Nil
}

pub fn a_key_for_reading_writes_nothing_test() -> Nil {
  use db <- support.with_database
  let context = support.hub(db, None)
  let #(secret, _) = key_support.of_local_user(context, "read")
  let assert #(200, _) =
    support.send(context, key_support.ask(secret, Get, "/api/v1/memories"))
  let path = "/api/v1/sessions/" <> support.fresh("s")
  let assert #(403, _) = support.send(context, message(secret, path))
  Nil
}

/// An answer to a question is text for the model and permits nothing, so a key
/// that may write may give it, unlike the answer to a card.
pub fn only_a_key_that_writes_answers_a_question_test() -> Nil {
  use db <- support.with_database
  let context = support.hub(db, None)
  let #(reader, _) = key_support.of_local_user(context, "read")
  let #(writer, _) = key_support.of_local_user(context, "write")
  let name = support.fresh("s")
  let turn = support.claimed(context, name)
  let path =
    "/api/v1/sessions/" <> name <> "/turns/" <> turn.id <> "/questions/no"
  let answer = fn(secret) {
    let body = [#("answer", json.string("December"))]
    support.send(context, support.post(path, secret, "q-1", body))
  }
  let assert #(403, refused) = answer(reader)
  assert string.contains(refused, "key_scope")
  let assert #(404, passed) = answer(writer)
  assert string.contains(passed, "unknown_question")
  support.drain(context)
}

pub fn a_revoked_or_expired_key_stops_at_once_test() -> Nil {
  use db <- support.with_database
  let context = support.hub(db, None)
  let #(revoked, id) = key_support.of_local_user(context, "read")
  let #(expired, other) = key_support.of_local_user(context, "read")
  let me = fn(secret) {
    support.send(context, key_support.ask(secret, Get, "/api/v1/me")).0
  }
  assert #(me(revoked), me(expired)) == #(200, 200)
  let assert #(200, _) =
    support.send(
      context,
      key_support.ask(support.access_token, Delete, "/api/v1/keys/" <> id),
    )
  let assert Ok(_) =
    pog.query(
      "update api_keys.key set expires_at = clock_timestamp() where id = $1",
    )
    |> pog.parameter(pog.text(other))
    |> pog.execute(db)
  assert #(me(revoked), me(expired)) == #(401, 401)
}

/// The key of a person of a company, as the person makes it in a browser.
fn key_of(context: Context, person: Person) -> String {
  let request =
    simulate.request(Post, "/api/v1/keys")
    |> simulate.json_body(key_support.wanted("script", "write", 1))
  let response = keys_api.create(request, context, person, [])
  assert response.status == 201
  support.text_of(simulate.read_body(response), "secret")
}

pub fn a_disabled_person_has_no_key_that_works_test() -> Nil {
  use db <- support.with_database
  let context = support.hub(db, None)
  let person = company_people.someone(db, "Kim")
  let secret = key_of(context, person)
  let me = fn() {
    support.send(context, key_support.ask(secret, Get, "/api/v1/me")).0
  }
  assert me() == 200
  // Shut out by any way: the hub asks about the owner at every request.
  let assert Ok(Nil) = people.disable(people.postgres(db), person_id: person.id)
  assert me() == 401
  // The command also ends the keys, so none comes back with the person.
  let assert Ok(_) = operator.run(db, operator.Disable(person.id))
  let assert Ok(_) = operator.run(db, operator.Enable(person.id))
  assert me() == 401
}

/// The secret and the id of a new key of a team.
fn team_key(
  context: Context,
  admin: Person,
  team: String,
) -> #(String, String) {
  let request =
    simulate.request(Post, "/api/v1/teams/" <> team <> "/keys")
    |> simulate.json_body(key_support.wanted("bot", "write", 1))
  let response = keys_api.create_of_team(request, context, admin, [team])
  assert response.status == 201
  let body = simulate.read_body(response)
  #(support.text_of(body, "secret"), support.text_of(body, "id"))
}

fn administrator(id: String) -> Person {
  people.Person(id:, issuer: "local", subject: id, name: "Admin")
}

pub fn a_key_of_a_team_stays_in_it_and_counts_against_it_test() -> Nil {
  use db <- support.with_database
  let sends = process.new_subject()
  let context =
    support.with_sandboxes(support.hub(
      db,
      Some(support.provider(sends, support.model, fn() { Nil })),
    ))
  use admin <- company_people.with_administrator(db)
  let member = company_people.someone(db, "Lee")
  let team = company_people.team_of(db, admin, member.id)
  // Only an administrator makes one.
  let request =
    simulate.request(Post, "/api/v1/teams/" <> team <> "/keys")
    |> simulate.json_body(key_support.wanted("bot", "write", 1))
  assert keys_api.create_of_team(request, context, member, [team]).status == 403
  let #(secret, id) = team_key(context, administrator(admin), team)
  let status = fn(path) {
    support.send(context, key_support.ask(secret, Get, path)).0
  }
  assert status("/api/v1/teams/" <> team <> "/board") == 200
  assert status("/api/v1/teams/another/board") == 403
  assert status("/api/v1/board") == 403
  assert status("/api/v1/memories") == 403
  let name = support.fresh("s")
  let path = "/api/v1/teams/" <> team <> "/sessions/" <> name
  support.drain(context)
  let assert #(202, _) = support.send(context, message(secret, path))
  // The team pays, and the principal of the key instead of any person.
  let principal = "service-" <> id
  let assert Ok(session) =
    context.conversations.find_team(principal, team, name)
  assert meter.payers(db, session)
    == Ok(["person/" <> principal, "team/" <> team])
  let #(_, body) = support.claim_until(context, "Hello", 1000)
  let turn =
    support.Turn(
      id: support.text_of(body, "turn_id"),
      token: support.text_of(body, "token"),
      claim_key: "",
    )
  let assert Ok(_) = operator.run(db, operator.LimitTeam(team, Some(0)))
  let #(status_of_call, refused) =
    support.call(
      context,
      turn,
      turn.token,
      "model-calls",
      "m-1",
      support.model_body(support.model),
    )
  assert status_of_call != 200 as refused
  assert access.may_work(context, session) == Ok(Nil)
  // Revocation stops the turn that the key began, and takes its role away.
  let ended =
    keys_api.revoke(
      simulate.request(Delete, "/"),
      context,
      administrator(admin),
      [id],
    )
  assert ended.status == 200
  assert access.may_work(context, session) == Error(access.NotActive)
  assert status("/api/v1/teams/" <> team <> "/board") == 401
  let assert Ok(changes) =
    rights.list_roles(
      rights.postgres(db),
      scope: "team/" <> team,
      person: admin,
    )
  let assert Ok(last) =
    list.filter(changes, fn(change) { change.member == principal })
    |> list.last
  assert last.role == None
}

pub fn a_personal_key_counts_against_its_owner_and_their_teams_test() -> Nil {
  use db <- support.with_database
  let context = support.hub(db, None)
  use admin <- company_people.with_administrator(db)
  let person = company_people.someone(db, "Max")
  let team = company_people.team_of(db, admin, person.id)
  let secret = key_of(context, person)
  let name = support.fresh("s")
  let assert #(202, _) =
    support.send(context, message(secret, "/api/v1/sessions/" <> name))
  let assert Ok(session) = context.conversations.find(person.id, name)
  assert meter.payers(db, session)
    == Ok(["person/" <> person.id, "team/" <> team])
  support.drain(context)
}

pub fn an_owner_has_a_limit_of_requests_for_all_keys_test() -> Nil {
  use db <- support.with_database
  let limits = key_limits.Limits(per_minute: 3, body_bytes: 200_000)
  let context = Context(..support.hub(db, None), key_limits: limits)
  let person = company_people.someone(db, "Ria")
  let #(one, two) = #(key_of(context, person), key_of(context, person))
  let ask = fn(secret) {
    support.send(context, key_support.ask(secret, Get, "/api/v1/me"))
  }
  assert #(ask(one).0, ask(two).0, ask(one).0) == #(200, 200, 200)
  let assert #(429, body) = ask(two)
  assert string.contains(body, "rate_limited")
  let other = company_people.someone(db, "Sol")
  assert ask(key_of(context, other)).0 == 200
}

pub fn an_owner_has_a_limit_of_the_body_of_a_request_test() -> Nil {
  use db <- support.with_database
  let limits = key_limits.Limits(per_minute: 100, body_bytes: 100)
  let context = Context(..support.hub(db, None), key_limits: limits)
  let #(secret, _) = key_support.of_local_user(context, "write")
  let path = "/api/v1/sessions/" <> support.fresh("s")
  let sized = fn(header, value) {
    support.send(
      context,
      message(secret, path) |> simulate.header(header, value),
    )
  }
  let assert #(413, body) = sized("content-length", "101")
  assert string.contains(body, "body_too_large")
  let assert #(411, _) = sized("transfer-encoding", "chunked")
  let assert #(202, _) = sized("content-length", "100")
  Nil
}

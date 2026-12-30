//// Team agents: only a member asks, the conversation is private to them and
//// every turn works in a sandbox of its own.

import gleam/http
import gleam/json
import gleam/option.{None, Some}
import gleam/string
import hub/access
import hub/company_people
import hub/context.{type Context, Context}
import hub/support
import identity
import people
import pog
import rights
import session_sandboxes
import sessions
import wisp
import wisp/simulate

const unknown = #(404, "{\"error\":\"unknown_session\"}")

fn hub(database: pog.Connection) -> Context {
  let context = support.with_sandboxes(support.hub(database, None))
  support.drain(context)
  context
}

fn path(team: String, name: String) -> String {
  "/api/v1/teams/" <> team <> "/sessions/" <> name
}

fn say(
  context: Context,
  team: String,
  name: String,
  text: String,
) -> #(Int, String) {
  let url = path(team, name) <> "/messages"
  let body = [#("text", json.string(text))]
  support.send(
    context,
    support.post(url, support.access_token, support.fresh("key"), body),
  )
}

fn look(context: Context, url: String) -> #(Int, String) {
  let request =
    simulate.request(http.Get, url)
    |> simulate.header("authorization", "Bearer " <> support.access_token)
  support.send(context, request)
}

fn press(context: Context, url: String) -> #(Int, String) {
  support.send(context, support.post(url, support.access_token, "stop", []))
}

/// Asks the agent of the team and claims the turn.
fn asked(context: Context, team: String, name: String) -> support.Turn {
  let question = support.fresh("question")
  let assert #(202, _) = say(context, team, name, question)
  let #(claim_key, body) = support.claim_until(context, question, 1000)
  support.Turn(
    id: support.text_of(body, "turn_id"),
    token: support.text_of(body, "token"),
    claim_key:,
  )
}

/// A team of the local user and the id of an administrator.
fn with_team(run: fn(pog.Connection, String, String) -> Nil) -> Nil {
  use database <- support.with_database
  use admin <- company_people.with_administrator(database)
  let team = company_people.team_of(database, admin, people.local_user.id)
  run(database, admin, team)
}

fn leave(
  database: pog.Connection,
  admin: String,
  team: String,
  member: String,
) -> Nil {
  let assert Ok(_) =
    rights.change_role(
      rights.postgres(database),
      scope: "team/" <> team,
      member:,
      role: None,
      seen: 1,
      person: admin,
    )
  Nil
}

fn session_id(
  database: pog.Connection,
  person: String,
  team: String,
  name: String,
) -> Result(String, rights.Refusal) {
  rights.find_team_session(rights.postgres(database), person:, team:, name:)
}

pub fn a_stranger_learns_nothing_and_stores_nothing_test() -> Nil {
  use database, admin, _ <- with_team
  let context = hub(database)
  let other =
    company_people.team_of(
      database,
      admin,
      company_people.someone(database, "Bo").id,
    )
  let name = support.fresh("plan")
  use team <- each([other, "no-such-team", "Not_A_Team"])
  assert say(context, team, name, "hello") == unknown
  assert look(context, path(team, name)) == unknown
  assert press(context, path(team, name) <> "/turns/t/stop") == unknown
  assert press(context, path(team, name) <> "/turns/t/approvals/a") == unknown
  let assert Error(_) = session_id(database, people.local_user.id, team, name)
  Nil
}

fn each(values: List(a), run: fn(a) -> Nil) -> Nil {
  case values {
    [] -> Nil
    [value, ..rest] -> {
      run(value)
      each(rest, run)
    }
  }
}

pub fn an_administrator_outside_the_team_gets_nothing_test() -> Nil {
  use database, admin, _ <- with_team
  let context = hub(database)
  let team =
    company_people.team_of(
      database,
      admin,
      company_people.someone(database, "Bo").id,
    )
  let person = people.Person(id: admin, issuer: "i", subject: "s", name: "A")
  let response =
    access.open_team_conversation(context, person, team, "plan", fn(_) {
      wisp.ok()
    })
  assert response.status == 404
}

pub fn without_sandboxes_a_team_message_is_refused_and_not_stored_test() -> Nil {
  use database, _, team <- with_team
  let context = support.hub(database, None)
  let name = support.fresh("plan")
  assert say(context, team, name, "hello")
    == #(409, "{\"error\":\"no_sandbox\"}")
  let assert Error(rights.NotFound) =
    session_id(database, people.local_user.id, team, name)
  Nil
}

pub fn a_claim_grants_the_sandbox_of_the_turn_only_test() -> Nil {
  use database, _, team <- with_team
  let context = hub(database)
  let question = support.fresh("question")
  let name = support.fresh("plan")
  let assert #(202, _) = say(context, team, name, question)
  let #(_, body) = support.claim_until(context, question, 1000)
  let turn = support.text_of(body, "turn_id")
  let sandbox = session_sandboxes.turn_name(turn)
  let key = identity.sandbox_key(secret: "test", name: sandbox)
  assert string.contains(body, "\"name\":\"" <> sandbox <> "\"")
  assert string.contains(body, "\"key\":\"" <> key <> "\"")
  assert string.contains(body, "\"home\":\"one_turn\"")
  assert !string.contains(body, "\"wake\"")
  assert !string.contains(body, "\"name\":\"local\"")
  let assert #(200, read) = look(context, path(team, name))
  assert string.contains(read, turn)
  // The personal route knows nothing of it, by name or by id.
  let assert Ok(id) = session_id(database, people.local_user.id, team, name)
  assert support.read(context, id) == unknown
  assert support.message(context, id, "sneak in") == unknown
  let assert #(200, _) =
    press(context, path(team, name) <> "/turns/" <> turn <> "/stop")
  Nil
}

fn admit(
  context: Context,
  turn: support.Turn,
  action: String,
) -> #(Int, String) {
  let secret = "launcher-secret"
  let context = Context(..context, launcher_token: Some(secret))
  let body = [
    #("operation_id", json.string(string.repeat("a", 32))),
    #("sandbox", json.string(session_sandboxes.turn_name(turn.id))),
    #("action", json.string(action)),
    #("turn_id", json.string(turn.id)),
    #("token", json.string(turn.token)),
  ]
  support.send(
    context,
    support.post("/internal/v1/sandbox-operations/admit", secret, "a", body),
  )
}

pub fn a_member_who_leaves_loses_the_running_turn_test() -> Nil {
  use database, admin, team <- with_team
  let context = hub(database)
  let name = support.fresh("plan")
  let turn = asked(context, team, name)
  let assert Ok(session) =
    session_id(database, people.local_user.id, team, name)
  leave(database, admin, team, people.local_user.id)
  assert access.may_work(context, session) == Error(access.NotActive)
  assert support.may_open_stream(context, people.local_user, turn.id)
    == Ok(None)
  assert admit(context, turn, "command")
    == #(403, "{\"error\":\"sandbox_not_allowed\"}")
  assert support.call(context, turn, turn.token, "renew", "r", [])
    == #(409, "{\"error\":\"turn_stopped\"}")
  assert look(context, path(team, name)) == unknown
}

pub fn two_members_in_a_row_share_nothing_test() -> Nil {
  use database, admin, _ <- with_team
  let context = hub(database)
  let first = company_people.someone(database, "Ann")
  let second = company_people.someone(database, "Bob")
  let team = company_people.team_of(database, admin, first.id)
  let assert Ok(_) =
    rights.change_role(
      rights.postgres(database),
      scope: "team/" <> team,
      member: second.id,
      role: Some(rights.Member),
      seen: 0,
      person: admin,
    )
  let name = support.fresh("plan")
  let ask = fn(person: people.Person) {
    let question = support.fresh("question")
    let response =
      access.open_team_conversation(context, person, team, name, fn(id) {
        let assert Ok(_) =
          context.accept_message(id, "r", question, sessions.per_turn_sandbox)
        wisp.ok()
      })
    assert response.status == 200
    let #(_, body) = support.claim_until(context, question, 1000)
    let assert Ok(session) = session_id(database, person.id, team, name)
    #(session, support.text_of(body, "turn_id"), body)
  }
  let #(a, a_turn, _) = ask(first)
  let #(b, b_turn, body) = ask(second)
  assert a != b
  assert a_turn != b_turn
  assert !string.contains(body, a_turn)
  assert support.may_open_stream(context, second, a_turn) == Ok(None)
  assert support.may_open_stream(context, first, a_turn) == Ok(Some(a))
  let response =
    access.require_conversation(context, second, a, fn(_) { wisp.ok() })
  assert response.status == 404
}

/// The board is personal: a turn of a team agent neither reads nor writes it.
pub fn a_team_turn_has_no_board_test() -> Nil {
  use database, _, team <- with_team
  let context = hub(database)
  let turn = asked(context, team, support.fresh("plan"))
  use action <- each(["list", "add", "model", "plan"])
  assert support.call(context, turn, turn.token, "tasks", "k-" <> action, [
      #("action", json.string(action)),
      #("title", json.string("x")),
    ])
    == #(403, "{\"error\":\"tool_denied\"}")
}

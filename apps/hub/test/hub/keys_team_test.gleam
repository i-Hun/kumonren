//// Keys of teams: who makes and ends them, that they need no person,
//// and that a lead of the team stands in where the agent waits for one.

import api_keys
import approval_rules
import approvals
import audit
import gleam/http.{type Method, Delete, Get, Put}
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/action_log_support
import hub/api_caller
import hub/claimed_meter
import hub/company_people
import hub/context.{type Context}
import hub/key_support
import hub/keys_api
import hub/money_wait
import hub/operator
import hub/send_record
import hub/send_support
import hub/support
import hub/turn_events/stream
import model_routes
import people
import rights
import sessions
import wisp/simulate

/// A hub with a receiver of sends, an administrator and a team without members.
type Company {
  Company(context: Context, admin: String, team: String)
}

fn with_company(run: fn(Company) -> Nil) -> Nil {
  use hub <- send_support.hub(Ok("delivered"))
  let context = support.with_sandboxes(hub.context)
  support.drain(context)
  use admin <- company_people.with_administrator(hub.database)
  let bo = company_people.someone(hub.database, "Bo").id
  run(Company(
    context:,
    admin:,
    team: company_people.team_of(hub.database, admin, bo),
  ))
}

fn appoint(company: Company, person: String, role: rights.Role) -> Nil {
  let assert Ok(rights.Done) =
    rights.change_role(
      rights.postgres(company.context.database),
      scope: "team/" <> company.team,
      member: person,
      role: Some(role),
      seen: 0,
      person: company.admin,
    )
  Nil
}

fn root(company: Company, name: String) -> String {
  "teams/" <> company.team <> "/sessions/" <> name
}

/// The local user with their token.
fn look(company: Company, path: String) -> #(Int, String) {
  simulate.request(Get, "/api/v1/" <> path)
  |> simulate.header("authorization", "Bearer " <> support.access_token)
  |> support.send(company.context, _)
}

fn session(company: Company, key: api_keys.Created, name: String) -> String {
  let name = key_support.full(key, name)
  let assert Ok(id) =
    company.context.conversations.find_team(key.principal, company.team, name)
  id
}

/// What this person hears when they change a key.
fn act(
  company: Company,
  by: String,
  method: Method,
  key: api_keys.Created,
) -> Int {
  let person = people.Person(id: by, issuer: "i", subject: "s", name: "Someone")
  let request =
    simulate.request(method, "/")
    |> simulate.json_body(json.object([#("limit_micro", json.int(5000))]))
  case method {
    Put -> keys_api.change(request, company.context, person, [key.id])
    _ -> keys_api.revoke(request, company.context, person, [key.id])
  }.status
}

pub fn only_an_administrator_makes_a_key_of_a_team_test() -> Nil {
  use company <- with_company
  let lead = company_people.someone(company.context.database, "Lea").id
  appoint(company, lead, rights.Lead)
  let make = fn(by, team) {
    key_support.make_for_team(company.context, by, team).status
  }
  assert make(lead, company.team) == 403
  assert make(company.admin, company.team) == 200
  assert make(company.admin, "no-such-team") == 404
  assert make(company.admin, "Not_A_Team") == 404
}

pub fn a_key_of_a_team_needs_no_person_test() -> Nil {
  use company <- with_company
  // No company vouches for the principal of the key, and nobody has to.
  let away = fn(_) { Error(people.TryAgain("the company is away")) }
  let provider = company_people.provider(300, away, away)
  let context = company_people.hub_of(company.context, provider)
  let key = key_support.team_key(context, company.admin, company.team)
  let turn = key_support.asked_in(context, key, root(company, "orders"))
  assert key_support.read(context, key, root(company, "orders")).0 == 200
  assert claimed_meter.payers(context.database, session(company, key, "orders"))
    == Ok([
      "key/" <> key.id,
      "person/" <> key.principal,
      "team/" <> company.team,
    ])
  assert send_support.send(context, turn, "c1", send_support.arguments)
    == send_support.waiting
  let id = send_record.request_id(turn.id, "c1")
  let assert Ok(Some(question)) = approvals.find_question(context.database, id)
  assert question.state == approvals.Open
  assert approval_rules.asked_of(context.database, id) == Ok([key.principal])

  // The agent of this team, and nothing else.
  let unknown = key_support.problem("unknown_session", 404)
  assert key_support.say(context, key, "orders", "r-1") == unknown
  let bo = company_people.someone(context.database, "Cy").id
  let other = company_people.team_of(context.database, company.admin, bo)
  let path = "teams/" <> other <> "/sessions/orders"
  assert key_support.say_to(context, key, path, "r-1") == unknown
  let refused = key_support.problem("not_for_keys", 401)
  assert key_support.read(context, key, "teams/" <> company.team <> "/board")
    == refused
  key_support.revoke(context, key)
}

/// The approval waits in a conversation that belongs to no person.
pub fn a_lead_of_the_team_answers_for_its_key_test() -> Nil {
  use company <- with_company
  let Company(context:, admin:, team:) = company
  let start = action_log_support.mark(context.database)
  let key = key_support.team_key(context, admin, team)
  let turn = key_support.asked_in(context, key, root(company, "orders"))
  assert send_support.send(context, turn, "c1", send_support.arguments)
    == send_support.waiting
  assert send_support.wait(context, turn).0 == 200
  let conversation = root(company, key_support.full(key, "orders"))
  let unknown = key_support.problem("unknown_session", 404)
  let session_id = session(company, key, "orders")
  let sees_events = fn() {
    case stream.next(context, api_caller.TokenHolder, session_id, turn.id, 0) {
      stream.Send(..) -> True
      stream.Retry | stream.Stop -> False
    }
  }
  // Neither a stranger nor a member finds it, whatever else they may do.
  assert look(company, conversation) == unknown
  appoint(company, people.local_user.id, rights.Member)
  assert look(company, conversation) == unknown
  assert !sees_events()

  let assert Ok(_) =
    rights.change_role(
      rights.postgres(context.database),
      scope: "team/" <> team,
      member: people.local_user.id,
      role: Some(rights.Lead),
      seen: 1,
      person: admin,
    )
  let assert #(200, shown) = look(company, conversation)
  assert sees_events()
  let assert [card] = send_support.cards_of(shown)
  let path =
    "/api/v1/"
    <> conversation
    <> "/turns/"
    <> turn.id
    <> "/approvals/"
    <> card.id
  let answer =
    support.post(path, support.access_token, "a", [
      #("decision", json.string("approve")),
      #("action_digest", json.string(card.digest)),
    ])
  assert support.send(context, answer).0 == 200
  // The log names the person, not only the key.
  let entries = action_log_support.after(context.database, start)
  let assert [entry] = action_log_support.named(entries, "key.answered")
  assert entry.action.actor == audit.Person(people.local_user.id)
  assert entry.action.on_behalf_of == Some(key.principal)
  assert entry.action.target == card.id
  let led = action_log_support.named(entries, "key.led")
  assert list.map(led, fn(entry) { entry.action.target })
    == ["key/" <> key.id, "key/" <> key.id]

  // Only the program begins a conversation: the key pays for no other.
  let new = root(company, key_support.full(key, "new"))
  let say = fn(path) {
    support.post("/api/v1/" <> path <> "/messages", support.access_token, "m", [
      #("text", json.string("Hello")),
    ])
    |> support.send(context, _)
  }
  assert say(new) == unknown
  assert say(conversation).0 == 202
  // What the program did stays readable after its key is gone.
  key_support.revoke(context, key)
  assert look(company, conversation).0 == 200
  assert sees_events()
}

pub fn only_a_committed_key_limit_change_wakes_money_waits_test() -> Nil {
  use company <- with_company
  let Company(context:, admin:, team:) = company
  let key = key_support.team_key(context, admin, team)
  let turn = support.fresh("judge")
  let db = context.database
  let other = company_people.someone(db, "Other")
  let assert Ok(Nil) = money_wait.start(db, turn)
  let assert Ok(Some(until)) = model_routes.money_wait(db, [turn])
  assert act(company, other.id, Put, key) == 404
  assert model_routes.money_wait(db, [turn]) == Ok(Some(until))
  assert act(company, admin, Put, key) == 204
  assert model_routes.money_wait(db, [turn]) == Ok(None)
}

pub fn a_key_of_a_team_ends_for_its_leads_and_administrators_test() -> Nil {
  use company <- with_company
  let Company(context:, admin:, team:) = company
  let lead = company_people.someone(context.database, "Lea").id
  let member = company_people.someone(context.database, "Max").id
  appoint(company, lead, rights.Lead)
  appoint(company, member, rights.Member)
  let #(first, second) = #(
    key_support.team_key(context, admin, team),
    key_support.team_key(context, admin, team),
  )
  assert key_support.say_to(context, first, root(company, "orders"), "r-1").0
    == 202
  // The money is the matter of the administrator.
  assert act(company, member, Put, first) == 404
  assert act(company, lead, Put, first) == 404
  assert act(company, admin, Put, first) == 204

  assert act(company, member, Delete, first) == 404
  assert act(company, lead, Delete, first) == 204
  assert act(company, lead, Delete, first) == 204
  assert act(company, admin, Delete, second) == 204
  assert key_support.say_to(context, first, root(company, "orders"), "r-2")
    == key_support.problem("key_revoked", 401)
  let session = session(company, first, "orders")
  give_up(context, session, 100)
  assert support.states(context, session) == [sessions.Failed("key_ended")]
}

/// Claims until this turn is given up.
fn give_up(context: Context, session: String, left: Int) -> Nil {
  assert left > 0 as "the turn still waits"
  case support.states(context, session) {
    [sessions.Running] -> {
      let _ = support.claim(context, support.fresh("claim"))
      give_up(context, session, left - 1)
    }
    _ -> Nil
  }
}

fn listed(company: Company, id: String) -> String {
  let person = people.Person(id:, issuer: "i", subject: "s", name: "Someone")
  let response =
    keys_api.index(simulate.request(Get, "/"), company.context, person, [])
  assert response.status == 200
  simulate.read_body(response)
}

pub fn an_administrator_sees_and_ends_every_key_test() -> Nil {
  use company <- with_company
  let Company(context:, admin:, team:) = company
  let ann = company_people.someone(context.database, "Ann")
  let lead = company_people.someone(context.database, "Lea").id
  appoint(company, lead, rights.Lead)
  let hers = key_support.key(context, ann.id)
  let of_team = key_support.team_key(context, admin, team)
  let sees = fn(person, key: api_keys.Created) {
    string.contains(listed(company, person), "\"id\":\"" <> key.id <> "\"")
  }
  assert #(sees(admin, hers), sees(admin, of_team)) == #(True, True)
  let owner = "Ann (" <> string.slice(ann.id, 0, 8) <> ")"
  assert string.contains(
    listed(company, admin),
    "\"owner_name\":\"" <> owner <> "\"",
  )
  assert #(sees(lead, hers), sees(lead, of_team)) == #(False, True)
  assert #(sees(ann.id, hers), sees(ann.id, of_team)) == #(True, False)

  // The limit of a person is theirs, the end is not.
  assert act(company, admin, Put, hers) == 404
  assert act(company, lead, Delete, hers) == 404
  assert act(company, admin, Delete, hers) == 204
  assert key_support.say(context, hers, "orders", "r-1")
    == key_support.problem("key_revoked", 401)
  key_support.revoke(context, of_team)
}

/// Whoever shuts a person out must not find their programs back with them.
pub fn the_keys_of_a_disabled_person_never_come_back_test() -> Nil {
  use company <- with_company
  let context = company.context
  let ann = company_people.someone(context.database, "Ann").id
  let key = key_support.key(context, ann)
  assert key_support.read(context, key, "sessions/orders").0 == 404
  let start = action_log_support.mark(context.database)
  let assert Ok(_) = operator.run(context.database, operator.Disable(ann))
  let assert Ok(_) = operator.run(context.database, operator.Enable(ann))
  assert key_support.read(context, key, "sessions/orders")
    == key_support.problem("key_revoked", 401)
  let assert [entry] =
    action_log_support.after(context.database, start)
    |> action_log_support.targeting("key/" <> key.id)
  assert entry.action.name == "key.revoked"
  assert entry.action.actor == audit.Installation
}

//// Team roles and the features of a hub through the public API.

import audit
import gleam/dynamic/decode
import gleam/http.{type Method, Get, Put}
import gleam/json
import gleam/list
import gleam/option.{None}
import gleam/string
import hub/action_log_support as log
import hub/api_session_support
import hub/company_people
import hub/key_support
import hub/support
import people
import wisp.{type Request}
import wisp/simulate

fn request(method: Method, path: String) -> Request {
  simulate.request(method, "/api/v1/" <> path)
  |> simulate.header("authorization", "Bearer " <> support.access_token)
}

pub fn a_role_is_given_and_taken_and_the_reading_is_recorded_test() -> Nil {
  use database <- support.with_database
  use admin <- company_people.with_administrator(database)
  let context = support.hub(database, None)
  let team = company_people.team_of(database, admin, people.local_user.id)
  company_people.lead(database, admin, team, people.local_user.id)
  let other = company_people.someone(database, "Colleague").id
  let members = "teams/" <> team <> "/members"
  let start = log.mark(database)
  let assert #(200, before) = support.send(context, request(Get, members))
  assert string.contains(before, "\"candidates\":[")
  assert string.contains(before, other)
  let read = log.targeting(log.after(database, start), "team/" <> team)
  assert list.map(log.who(read), fn(entry) { entry.0 }) == ["team.read"]
  let put = fn(role, seen) {
    request(Put, members <> "/" <> other)
    |> simulate.json_body(
      json.object([#("role", role), #("seen", json.int(seen))]),
    )
    |> support.send(context, _)
  }
  assert put(json.string("lead"), 0) == #(204, "")
  // What was seen before this change changes nothing.
  assert put(json.null(), 0) == #(409, "{\"error\":\"role_changed\"}")
  assert put(json.null(), 1) == #(204, "")
  let assert #(200, after) = support.send(context, request(Get, members))
  assert string.contains(after, "\"role\":null")
  // The history names the person still, the members do not.
  let assert Ok(#(listed, _)) = string.split_once(after, "\"candidates\":")
  assert !string.contains(listed, other)
}

pub fn a_waiting_person_is_not_offered_and_gets_no_role_test() -> Nil {
  use database <- support.with_database
  use admin <- company_people.with_administrator(database)
  let context = support.hub(database, None)
  let team = company_people.team_of(database, admin, people.local_user.id)
  company_people.lead(database, admin, team, people.local_user.id)
  let waiting = company_people.waiting(database, "Waiting").id
  let members = "teams/" <> team <> "/members"
  let assert #(200, before) = support.send(context, request(Get, members))
  assert !string.contains(before, waiting)
  let put =
    request(Put, members <> "/" <> waiting)
    |> simulate.json_body(
      json.object([#("role", json.string("lead")), #("seen", json.int(0))]),
    )
  assert support.send(context, put)
    == #(422, "{\"error\":\"person_not_active\"}")
  let assert #(200, after) = support.send(context, request(Get, members))
  assert !string.contains(after, waiting)
}

/// A key of a team has a role there and is no member of it: nobody can let it in
/// again once it is taken out. Its keys have a page of their own.
pub fn a_key_of_a_team_is_not_listed_as_its_member_test() -> Nil {
  use database <- support.with_database
  use admin <- company_people.with_administrator(database)
  let context = support.hub(database, None)
  let team = company_people.team_of(database, admin, people.local_user.id)
  company_people.lead(database, admin, team, people.local_user.id)
  let key = key_support.team_key(context, admin, team)
  let assert #(200, answer) =
    support.send(context, request(Get, "teams/" <> team <> "/members"))
  let person = {
    use id <- decode.field("id", decode.string)
    use seen <- decode.field("seen", decode.int)
    decode.success(#(id, seen))
  }
  let assert Ok(members) =
    json.parse(answer, decode.at(["members"], decode.list(person)))
  assert members == [#(people.local_user.id, 2)]
  let assert Ok(candidates) =
    json.parse(answer, decode.at(["candidates"], decode.list(person)))
  assert !list.any(candidates, fn(p) { p.0 == key.principal })
}

pub fn a_team_that_one_may_not_manage_looks_missing_test() -> Nil {
  use database <- support.with_database
  use admin <- company_people.with_administrator(database)
  let context = support.hub(database, None)
  let team = company_people.team_of(database, admin, people.local_user.id)
  let start = log.mark(database)
  let answer = fn(name) {
    support.send(context, request(Get, "teams/" <> name <> "/members"))
  }
  assert answer(team) == answer("no-such-team")
  assert answer(team) == #(404, "{\"error\":\"unknown_team\"}")
  let refused = log.targeting(log.after(database, start), "team")
  assert list.all(log.who(refused), fn(entry) { entry.3 == audit.Denied })
  assert refused != []
  let assert #(200, listed) = support.send(context, request(Get, "teams"))
  assert !string.contains(listed, team)
}

/// The grant itself comes from the provider only, so no request gives it.
pub fn a_grant_is_withdrawn_and_allowed_to_be_asked_for_again_test() -> Nil {
  use database <- support.with_database
  let #(context, browser, _) =
    api_session_support.company(support.hub(database, None), "Ada")
  let grant = fn() {
    api_session_support.ask(browser, Get, "/api/v1/background")
    |> support.send(context, _)
  }
  let allow = fn(allowed) {
    api_session_support.ask(browser, Put, "/api/v1/background")
    |> api_session_support.with_key(browser.form_key)
    |> simulate.json_body(json.object([#("allowed", json.bool(allowed))]))
    |> support.send(context, _)
  }
  assert allow(False) == #(204, "")
  assert grant() == #(200, "{\"grant\":\"withdrawn\"}")
  assert allow(True) == #(204, "")
  assert grant() == #(200, "{\"grant\":\"absent\"}")
}

pub fn the_agents_answer_says_which_features_are_configured_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let assert #(200, told) = support.send(context, request(Get, "agents"))
  assert string.contains(told, "\"mattermost\":false,\"company_sign_in\":false")
}

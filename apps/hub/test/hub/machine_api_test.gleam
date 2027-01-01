import gleam/http.{Delete, Get, Post, Put}
import gleam/http/response
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/agent_support
import hub/api_session_support as browser
import hub/company_people
import hub/conversation_list_support as conversations
import hub/key_support
import hub/router
import hub/support
import people
import sessions
import wisp/simulate

pub fn machine_operations_refuse_unauthenticated_requests_test() -> Nil {
  let context =
    support.without_database(support.access_token, fn(_, _, _, _) {
      Error(sessions.UnknownSession)
    })
  use #(method, path) <- list.each([
    #(Post, "machines"),
    #(Get, "machines"),
    #(Delete, "machines/id"),
    #(Put, "sessions/name/machine"),
    #(Post, "machine/claim"),
    #(Post, "machine/complete"),
  ])
  let request = simulate.request(method, "/api/v1/" <> path)
  assert support.send(context, request)
    == #(401, "{\"error\":\"unauthorized\"}")
    as path
}

pub fn only_the_person_who_registered_can_select_or_revoke_a_machine_test() -> Nil {
  use database <- support.with_database
  let local = support.hub(database, None)
  let #(company, ada, owner) = browser.company(local, "Ada")
  let own = fn(method, path) {
    browser.ask(ada, method, "/api/v1/" <> path)
    |> browser.with_key(ada.form_key)
  }
  let registration =
    own(Post, "machines")
    |> simulate.json_body(json.object([]))
    |> router.handle(company)
  assert registration.status == 201
  assert response.get_header(registration, "cache-control") == Ok("no-store")
  let body = simulate.read_body(registration)
  let id = support.text_of(body, "id")
  let credential = support.text_of(body, "credential")
  let listed = support.send(company, own(Get, "machines"))
  assert listed
    == #(200, "{\"machines\":[{\"id\":\"" <> id <> "\",\"name\":\"\"}]}")
  assert !string.contains(listed.1, credential)
  let as_local = fn(method, path) {
    simulate.request(method, "/api/v1/" <> path)
    |> simulate.header("authorization", "Bearer " <> support.access_token)
  }
  let others = support.send(local, as_local(Get, "machines"))
  assert others.0 == 200
  assert !string.contains(others.1, id)

  // The two people use the same name for different conversations.
  let name = support.fresh("private")
  let question =
    browser.message(ada, name, "Hello")
    |> browser.with_key(ada.form_key)
  assert support.send(company, question).0 == 202
  let assert Ok(session_id) = company.conversations.find(owner, name)
  assert support.message(local, name, "Hello").0 == 202
  let select = fn(as_person, name) {
    as_person(Put, "sessions/" <> name <> "/machine")
    |> simulate.json_body(json.object([#("id", json.string(id))]))
  }
  assert support.send(local, select(as_local, name)).0 == 404
  assert support.send(local, as_local(Delete, "machines/" <> id)).0 == 404
  assert support.send(company, select(own, name)).0 == 204

  // Even a valid machine credential cannot act as the person.
  let impersonation =
    simulate.request(Get, "/api/v1/machines")
    |> simulate.header("authorization", "Bearer " <> credential)
  assert support.send(local, impersonation).0 == 401
  assert support.send(company, own(Delete, "machines/" <> id)).0 == 204
  assert support.send(company, select(own, name)).0 == 404
  assert support.send(company, own(Get, "machines"))
    == #(200, "{\"machines\":[]}")
  let own_id =
    support.send(
      local,
      as_local(Post, "machines") |> simulate.json_body(json.object([])),
    )
  let machine = support.text_of(own_id.1, "id")
  let foreign =
    as_local(Put, "sessions/" <> session_id <> "/machine")
    |> simulate.json_body(json.object([#("id", json.string(machine))]))
  assert support.send(local, foreign) == conversations.unknown
  assert support.send(local, as_local(Delete, "machines/" <> machine)).0 == 204
}

pub fn team_program_and_written_agent_conversations_are_not_personal_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let person = people.local_user
  let registered =
    support.send(
      context,
      support.post("/api/v1/machines", support.access_token, "new", []),
    )
  assert registered.0 == 201
  let id = support.text_of(registered.1, "id")
  let select = fn(name) {
    let request =
      simulate.request(Put, "/api/v1/sessions/" <> name <> "/machine")
      |> simulate.header("authorization", "Bearer " <> support.access_token)
      |> simulate.json_body(json.object([#("id", json.string(id))]))
    support.send(context, request)
  }
  {
    use admin <- company_people.with_administrator(database)
    let team = company_people.team_of(database, admin, person.id)
    let session =
      conversations.say(context, person, Some(team), "ours", "Hello")
    assert select(session) == conversations.unknown
  }

  let key = key_support.key(context, person.id)
  assert key_support.say(context, key, "orders", "orders").0 == 202
  assert select(key_support.full(key, "orders")) == conversations.unknown
  key_support.revoke(context, key)

  let agent = support.fresh("agent")
  agent_support.publish(database, "company", agent, 1, "", "Help.")
  let name = support.fresh("named")
  let question =
    support.post(
      "/api/v1/sessions/" <> name <> "/messages",
      support.access_token,
      "ask",
      [
        #("text", json.string("Hello")),
        #("agent", json.string("company/" <> agent)),
      ],
    )
  assert support.send(context, question).0 == 202
  assert select(name) == conversations.unknown
  let revoke =
    simulate.request(Delete, "/api/v1/machines/" <> id)
    |> simulate.header("authorization", "Bearer " <> support.access_token)
  assert support.send(context, revoke).0 == 204
}

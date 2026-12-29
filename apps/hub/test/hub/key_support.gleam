//// Keys of people, and programs that use them.

import api_keys
import gleam/http.{type Method, Get}
import gleam/json
import gleam/option.{type Option, None, Some}
import hub/context.{type Context}
import hub/new_key_api
import hub/support.{type Turn}
import people
import storage
import usage
import wisp.{type Request, type Response}
import wisp/simulate

pub const limit_micro = 1_000_000

/// A key that ends in an hour.
pub fn key(context: Context, person_id: String) -> api_keys.Created {
  key_for(context, person_id, team: None, agent: None, seconds: 3600)
}

/// The key as `hub/keys_api` makes it.
pub fn key_for(
  context: Context,
  person_id: String,
  team team: Option(String),
  agent agent: Option(String),
  seconds seconds: Int,
) -> api_keys.Created {
  let assert Ok(created) = {
    use transaction <- storage.transaction(context.database, on_failure: fn(_) {
      api_keys.CreateTrouble(api_keys.TryAgain)
    })
    api_keys.create(
      transaction,
      owner: api_keys.Person(person_id),
      request_key: support.fresh("k"),
      name: "Nightly report",
      team:,
      agent:,
      seconds:,
    )
  }
  limit(context, created, limit_micro)
  created
}

/// The same through the API, for a team and by this administrator.
pub fn team_key(
  context: Context,
  admin: String,
  team: String,
) -> api_keys.Created {
  let response = make_for_team(context, admin, team)
  let body = simulate.read_body(response)
  assert response.status == 200 as body
  let id = support.text_of(body, "id")
  let secret = support.text_of(body, "secret")
  api_keys.Created(id:, principal: "service-" <> id, secret:, expires_at: 0)
}

pub fn make_for_team(context: Context, by: String, team: String) -> Response {
  let person = people.Person(id: by, issuer: "i", subject: "s", name: "Someone")
  let body = [
    #("name", json.string("Alerts")),
    #("days", json.int(30)),
    #("limit_micro", json.int(limit_micro)),
  ]
  support.post("/", "", support.fresh("k"), body)
  |> new_key_api.create_of_team(context, person, [team])
}

pub fn limit(context: Context, key: api_keys.Created, limit_micro: Int) -> Nil {
  let assert Ok(Nil) =
    usage.set_limit(
      usage.postgres(context.database),
      account: api_keys.account(key.id),
      period: context.period,
      limit_micro: Some(limit_micro),
    )
  Nil
}

pub fn revoke(context: Context, key: api_keys.Created) -> Nil {
  let assert Ok(Some(api_keys.RevokedNow)) =
    api_keys.revoke(context.database, key_id: key.id)
  Nil
}

/// The name that a conversation of the key has for its owner.
pub fn full(key: api_keys.Created, name: String) -> String {
  "key-" <> key.id <> "-" <> name
}

pub fn request(key: api_keys.Created, method: Method, path: String) -> Request {
  simulate.request(method, "/api/v1/" <> path)
  |> simulate.header("authorization", "Bearer " <> key.secret)
}

pub fn read(
  context: Context,
  key: api_keys.Created,
  path: String,
) -> #(Int, String) {
  support.send(context, request(key, Get, path))
}

/// The text is the idempotency key too.
pub fn say(
  context: Context,
  key: api_keys.Created,
  name: String,
  text: String,
) -> #(Int, String) {
  say_to(context, key, "sessions/" <> name, text)
}

/// The same with the path of the conversation, as one with a team.
pub fn say_to(
  context: Context,
  key: api_keys.Created,
  conversation: String,
  text: String,
) -> #(Int, String) {
  let path = "/api/v1/" <> conversation <> "/messages"
  support.send(
    context,
    support.post(path, key.secret, text, [#("text", json.string(text))]),
  )
}

/// A turn that answers a new message of the program.
pub fn asked(context: Context, key: api_keys.Created, name: String) -> Turn {
  asked_in(context, key, "sessions/" <> name)
}

pub fn asked_in(
  context: Context,
  key: api_keys.Created,
  conversation: String,
) -> Turn {
  let question = support.fresh("question")
  let assert #(202, _) = say_to(context, key, conversation, question)
  let #(claim_key, body) = support.claim_until(context, question, 1000)
  support.Turn(
    id: support.text_of(body, "turn_id"),
    token: support.text_of(body, "token"),
    claim_key:,
  )
}

/// The session behind a conversation of the key.
pub fn session(
  context: Context,
  key: api_keys.Created,
  person_id: String,
  name: String,
) -> String {
  let assert Ok(id) = context.conversations.find(person_id, full(key, name))
  id
}

pub fn problem(code: String, status: Int) -> #(Int, String) {
  #(status, "{\"error\":\"" <> code <> "\"}")
}

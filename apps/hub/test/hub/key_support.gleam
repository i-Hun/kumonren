//// Keys of people, and programs that use them.

import api_keys
import gleam/http.{type Method, Get}
import gleam/json
import gleam/option.{type Option, None, Some}
import hub/context.{type Context}
import hub/support.{type Turn}
import storage
import usage
import wisp.{type Request}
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
    use tx <- storage.transaction(context.db, on_failure: fn(_) {
      api_keys.CreateTrouble(api_keys.TryAgain)
    })
    api_keys.create(
      tx,
      person_id:,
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

pub fn limit(context: Context, key: api_keys.Created, limit_micro: Int) -> Nil {
  let assert Ok(Nil) =
    usage.set_limit(
      usage.postgres(context.db),
      account: api_keys.account(key.id),
      period: context.period,
      limit_micro: Some(limit_micro),
    )
  Nil
}

pub fn revoke(
  context: Context,
  key: api_keys.Created,
  person_id: String,
) -> Nil {
  let assert Ok(Some(api_keys.RevokedNow)) =
    api_keys.revoke(context.db, person_id:, key_id: key.id)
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
  let path = "/api/v1/sessions/" <> name <> "/messages"
  support.send(
    context,
    support.post(path, key.secret, text, [#("text", json.string(text))]),
  )
}

/// A turn that answers a new message of the program.
pub fn asked(context: Context, key: api_keys.Created, name: String) -> Turn {
  let question = support.fresh("question")
  let assert #(202, _) = say(context, key, name, question)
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

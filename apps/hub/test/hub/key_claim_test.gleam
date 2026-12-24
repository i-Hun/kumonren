//// A message of a key that no longer works is never answered, unless its turn
//// has begun.

import api_keys
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/http.{Delete}
import gleam/json
import gleam/option.{None, Some}
import gleam/string
import hub/company_people
import hub/context.{type Context, Context}
import hub/key_support
import hub/support
import people
import pog
import sessions

fn say(
  context: Context,
  secret: String,
  name: String,
  key: String,
  text: String,
) -> Nil {
  let path = "/api/v1/sessions/" <> name <> "/messages"
  let request = support.post(path, secret, key, [#("text", json.string(text))])
  let assert #(202, _) = support.send(context, request)
  Nil
}

fn revoke(context: Context, id: String) -> Nil {
  let request =
    key_support.ask(support.access_token, Delete, "/api/v1/keys/" <> id)
  let assert #(200, _) = support.send(context, request)
  Nil
}

/// The person's message that waits behind the key's turn is answered instead.
fn refused_then_next(context: Context, name: String) -> Nil {
  assert support.claim(context, support.fresh("claim")) == #(204, "")
  let assert #(200, body) = support.claim(context, support.fresh("claim"))
  assert support.text_of(body, "question") == "after " <> name
  assert support.states(context, name)
    == [sessions.Failed("key_not_active"), sessions.Running]
  support.drain(context)
}

pub fn a_revoked_key_has_its_waiting_message_refused_test() -> Nil {
  use db <- support.with_database
  let context = support.hub(db, None)
  support.drain(context)
  let #(secret, id) = key_support.of_local_user(context, "write")
  let name = support.fresh("s")
  say(context, secret, name, "r-1", "of key " <> name)
  say(context, support.access_token, name, "r-2", "after " <> name)
  revoke(context, id)
  refused_then_next(context, name)
}

pub fn an_expired_key_has_its_waiting_message_refused_test() -> Nil {
  use db <- support.with_database
  let context = support.hub(db, None)
  support.drain(context)
  let #(secret, id) = key_support.of_local_user(context, "write")
  let name = support.fresh("s")
  say(context, secret, name, "r-1", "of key " <> name)
  say(context, support.access_token, name, "r-2", "after " <> name)
  let assert Ok(_) =
    pog.query(
      "update api_keys.key set expires_at = clock_timestamp() where id = $1",
    )
    |> pog.parameter(pog.text(id))
    |> pog.execute(db)
  refused_then_next(context, name)
}

pub fn a_message_of_a_key_is_never_a_correction_test() -> Nil {
  use db <- support.with_database
  let context = support.hub(db, None)
  support.drain(context)
  let #(secret, _) = key_support.of_local_user(context, "write")
  let name = support.fresh("s")
  say(context, support.access_token, name, "r-1", "of person " <> name)
  let _ = support.claim_until(context, "of person " <> name, 1000)
  say(context, secret, name, "r-2", "of key " <> name)
  let assert Ok([_, queued]) =
    sessions.read_session(context.turns, session_id: name)
  assert #(queued.turn, queued.correction_read) == #(None, None)
  support.drain(context)
}

fn claimed_by(context: Context, question: String) -> support.Turn {
  let #(claim_key, body) = support.claim_until(context, question, 1000)
  support.Turn(
    id: support.text_of(body, "turn_id"),
    token: support.text_of(body, "token"),
    claim_key:,
  )
}

pub fn a_turn_that_has_begun_goes_on_after_the_key_ended_test() -> Nil {
  use db <- support.with_database
  let sends = process.new_subject()
  let provider = support.provider(sends, support.model, fn() { Nil })
  let context = support.hub(db, Some(provider))
  support.drain(context)
  let #(secret, id) = key_support.of_local_user(context, "write")
  let name = support.fresh("s")
  say(context, secret, name, "r-1", "of key " <> name)
  let turn = claimed_by(context, "of key " <> name)
  let model = support.model_body(support.model)
  let assert #(200, _) =
    support.call(context, turn, turn.token, "model-calls", "m-1", model)
  revoke(context, id)
  let assert Ok(Nil) = sessions.release_claim(db, turn.id, 1)
  let assert #(200, body) = support.claim(context, support.fresh("claim"))
  assert support.text_of(body, "turn_id") == turn.id
  support.drain(context)
}

pub fn a_claim_without_work_does_not_count_as_begun_test() -> Nil {
  use db <- support.with_database
  let context = support.hub(db, None)
  support.drain(context)
  let #(secret, id) = key_support.of_local_user(context, "write")
  let name = support.fresh("s")
  say(context, secret, name, "r-1", "of key " <> name)
  let turn = claimed_by(context, "of key " <> name)
  let assert Ok(Nil) = sessions.release_claim(db, turn.id, 1)
  // Nobody knows about the key: no grant, and no later claim skips the check.
  let blind = Context(..context, keys: api_keys.postgres(support.nowhere()))
  let assert #(503, _) = support.claim(blind, support.fresh("claim"))
  revoke(context, id)
  let assert Ok(Nil) = sessions.release_claim(db, turn.id, 2)
  assert support.claim(context, support.fresh("claim")) == #(204, "")
  assert support.states(context, name) == [sessions.Failed("key_not_active")]
}

pub fn a_task_started_with_a_revoked_key_is_refused_test() -> Nil {
  use db <- support.with_database
  let context = support.with_sandboxes(support.hub(db, None))
  use admin <- company_people.with_administrator(db)
  let team = company_people.team_of(db, admin, people.local_user.id)
  support.drain(context)
  let #(secret, id) = key_support.of_local_user(context, "write")
  let board = "/api/v1/teams/" <> team <> "/board"
  let title = support.fresh("Task")
  let add =
    support.post(board, secret, "t-1", [
      #("title", json.string(title)),
      #("body", json.string("Do it")),
      #("assignee", json.string("agent")),
    ])
  let assert #(200, added) = support.send(context, add)
  let assert Ok(task) =
    json.parse(added, decode.at(["task", "id"], decode.string))
  let start =
    support.post(board <> "/" <> task <> "/actions", secret, "a-1", [
      #("action", json.string("start")),
      #("revision", json.int(0)),
    ])
  let assert #(200, _) = support.send(context, start)
  revoke(context, id)
  assert support.claim(context, support.fresh("claim")) == #(204, "")
  let assert #(200, shown) =
    support.send(
      context,
      key_support.ask(support.access_token, http.Get, board <> "/" <> task),
    )
  assert string.contains(shown, "key_not_active")
}

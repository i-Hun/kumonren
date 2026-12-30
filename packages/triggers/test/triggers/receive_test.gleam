//// Event checks through the public receiver on a real PostgreSQL database.

import envoy
import gleam/bit_array
import gleam/crypto
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import pog
import storage
import trigger_events
import triggers

const master = "a secret of the installation, long enough"

const now = 1_767_225_600

fn with_hook(
  plan: triggers.Plan,
  run: fn(pog.Connection, String, String) -> Nil,
) -> Nil {
  let assert Ok(address) = envoy.get("DATABASE_URL")
  let assert Ok(config) =
    storage.pool(process.new_name("test_pool"), address, 4)
  let assert Ok(started) = pog.start(config)
  let database = started.data
  let person = "receive-" <> int.to_string(int.random(1_000_000_000))
  let draft =
    triggers.draft(None, "Report", "Do it", None, plan, None, triggers.kept)
  let assert Ok(id) = triggers.create(database, person, draft, now:)
  run(database, id, person)
  let assert Ok(True) = triggers.remove(database, person, id)
  process.send_exit(started.pid)
}

fn send(
  database: pog.Connection,
  id: String,
  headers: List(#(String, String)),
  body: BitArray,
) -> Result(trigger_events.Received, trigger_events.NotReceived) {
  let event = trigger_events.incoming(id, headers, body)
  trigger_events.receive(database, master:, event:, now:)
}

fn token(id: String) -> List(#(String, String)) {
  [#("x-token", trigger_events.secret(master, id))]
}

/// The headers that a program with a library of Standard Webhooks sends.
fn standard(
  salt: String,
  id: String,
  time: Int,
  body: String,
) -> List(#(String, String)) {
  let assert "whsec_" <> encoded = trigger_events.secret(master, salt)
  let assert Ok(key) = bit_array.base64_decode(encoded)
  let time = int.to_string(time)
  let signature =
    <<id:utf8, ".":utf8, time:utf8, ".":utf8, body:utf8>>
    |> crypto.hmac(crypto.Sha256, key)
    |> bit_array.base64_encode(True)
  [
    #("webhook-id", id),
    #("webhook-timestamp", time),
    #("webhook-signature", "v1,other v1," <> signature),
  ]
}

pub fn a_signed_event_of_now_is_taken_test() -> Nil {
  use database, id, _person <- with_hook(triggers.event(triggers.standard, None))
  let headers = standard(id, "m1", now - 100, "body")
  assert send(database, id, headers, <<"body":utf8>>)
    == Ok(trigger_events.Accepted)
  assert send(database, id, headers, <<"body":utf8>>)
    == Ok(trigger_events.Repeated)
  // Another body, a time too far away and no signature at all.
  assert send(database, id, headers, <<"other":utf8>>)
    == Error(trigger_events.Unauthorized)
  assert send(database, id, standard(id, "m2", now - 400, "body"), <<
      "body":utf8,
    >>)
    == Error(trigger_events.Unauthorized)
  assert send(database, id, [], <<"body":utf8>>)
    == Error(trigger_events.Unauthorized)
}

pub fn a_signature_of_the_body_is_taken_with_or_without_its_word_test() -> Nil {
  use database, id, _person <- with_hook(triggers.event(
    triggers.signed("x-signature"),
    None,
  ))
  let body = <<"body":utf8>>
  let signature =
    body
    |> crypto.hmac(crypto.Sha256, <<trigger_events.secret(master, id):utf8>>)
    |> bit_array.base16_encode
  assert send(database, id, [#("x-signature", signature)], body)
    == Ok(trigger_events.Accepted)
  let prefixed = [#("x-signature", "sha256=" <> string.lowercase(signature))]
  assert send(database, id, prefixed, body) == Ok(trigger_events.Repeated)
  assert send(database, id, [#("x-signature", signature)], <<"body!":utf8>>)
    == Error(trigger_events.Unauthorized)
}

pub fn the_secret_itself_is_taken_in_its_header_test() -> Nil {
  use database, id, _person <- with_hook(triggers.event(
    triggers.token("x-token"),
    None,
  ))
  let body = <<"body":utf8>>
  assert send(database, id, token(id), body) == Ok(trigger_events.Accepted)
  assert send(database, id, token(id <> "-other"), body)
    == Error(trigger_events.Unauthorized)
  assert send(
      database,
      id,
      [#("other", trigger_events.secret(master, id))],
      body,
    )
    == Error(trigger_events.Unauthorized)
}

pub fn authorization_precedes_the_paused_and_text_checks_test() -> Nil {
  use database, id, person <- with_hook(triggers.event(
    triggers.token("x-token"),
    None,
  ))
  assert send(database, id, token(id), <<"a\u{0}b":utf8>>)
    == Error(trigger_events.NotText)
  assert send(database, id, token(id), <<255>>) == Error(trigger_events.NotText)
  let assert Ok(True) = triggers.pause(database, person, id)
  assert send(database, id, [], <<255>>) == Error(trigger_events.Unauthorized)
  assert send(database, id, token(id), <<255>>)
    == Error(trigger_events.TriggerPaused)
}

pub fn a_narrowed_trigger_takes_only_the_events_with_its_values_test() -> Nil {
  let only = Some(triggers.only("pull.action", ["opened", "synchronize"]))
  use database, id, _person <- with_hook(triggers.event(
    triggers.token("x-token"),
    only,
  ))
  let send_body = fn(body: String) {
    send(database, id, token(id), <<body:utf8>>)
  }
  assert send_body("{\"pull\":{\"action\":\"opened\"}}")
    == Ok(trigger_events.Accepted)
  assert send_body("{\"pull\":{\"action\":\"closed\"}}")
    == Ok(trigger_events.Ignored)
  // Another event of the same program has no such field.
  assert send_body("{\"action\":\"opened\"}") == Ok(trigger_events.Ignored)
  assert send_body("{\"pull\":\"opened\"}") == Ok(trigger_events.Ignored)
  assert send_body("action=opened") == Error(trigger_events.NotJson)
  assert send(database, id, [], <<"{}":utf8>>)
    == Error(trigger_events.Unauthorized)
}

pub fn a_filter_reads_numbers_and_truth_values_as_json_writes_them_test() -> Nil {
  let cases = [
    #("n", "7", "{\"n\":7}", "{\"n\":8}"),
    #("draft", "false", "{\"draft\":false}", "{\"draft\":true}"),
  ]
  use #(field, value, wanted, ignored) <- list.each(cases)
  let only = Some(triggers.only(field, [value]))
  use database, id, _person <- with_hook(triggers.event(
    triggers.token("x-token"),
    only,
  ))
  assert send(database, id, token(id), <<wanted:utf8>>)
    == Ok(trigger_events.Accepted)
  assert send(database, id, token(id), <<ignored:utf8>>)
    == Ok(trigger_events.Ignored)
}

pub fn only_wanted_events_are_refused_when_the_trigger_is_full_test() -> Nil {
  let only = Some(triggers.only("action", ["opened"]))
  use database, id, _person <- with_hook(triggers.event(
    triggers.token("x-token"),
    only,
  ))
  let headers = token(id)
  let body = fn(n: Int) {
    <<"{\"action\":\"opened\",\"n\":":utf8, int.to_string(n):utf8, "}":utf8>>
  }
  int.range(
    from: 1,
    to: trigger_events.waiting_limit + 1,
    with: Nil,
    run: fn(_, n) {
      assert send(database, id, headers, body(n)) == Ok(trigger_events.Accepted)
    },
  )
  assert send(database, id, headers, <<"{\"action\":\"closed\"}":utf8>>)
    == Ok(trigger_events.Ignored)
  assert send(database, id, headers, <<"action=opened":utf8>>)
    == Error(trigger_events.NotJson)
  assert send(database, id, headers, body(1)) == Error(trigger_events.Busy)
  assert send(database, id, headers, body(trigger_events.waiting_limit + 1))
    == Error(trigger_events.Busy)
}

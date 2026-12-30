//// Slice: another program sends an event to a trigger. It is taken only if its
//// check passes, and once.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import pog.{type Connection} as _
import triggers/domain.{type Only, Only}
import triggers/receive/postgres.{type Hook}

/// How far the time of a signed event may be from ours.
const tolerance_seconds = 300

/// For how long an equal body with a token is one event: the time of a repeated
/// send. Whoever holds the token can send anything, so later it is new.
const repeat_seconds = 600

/// How many events of one trigger wait to be sent.
pub const waiting_limit = 100

pub type Event {
  Event(
    trigger_id: String,
    /// Header names in lower case, as the server gives them.
    headers: List(#(String, String)),
    body: BitArray,
  )
}

pub type Received {
  Accepted
  /// Taken before.
  Repeated
  /// The trigger is narrowed to other events: no run.
  Ignored
}

pub type NotReceived {
  /// No such trigger, or the check did not pass. The sender learns no more.
  Unauthorized
  TriggerPaused
  /// The body is not text.
  NotText
  /// The trigger reads a field of the body, and the body is not JSON.
  NotJson
  TooMany
  NotStored(postgres.Failure)
}

/// The secret of one trigger, as a person gives it to their program. It is
/// derived from the secret of the installation and not stored.
pub fn secret(master: String, salt: String) -> String {
  "whsec_" <> bit_array.base64_encode(key(master, salt), True)
}

fn key(master: String, salt: String) -> BitArray {
  <<"kumonren.event/":utf8, salt:utf8>>
  |> crypto.hmac(crypto.Sha256, <<master:utf8>>)
}

pub fn handle(
  transaction: Connection,
  master: String,
  event: Event,
  now now: Int,
) -> Result(Received, NotReceived) {
  use found <- result.try(
    postgres.find(transaction, event.trigger_id) |> result.map_error(NotStored),
  )
  use hook <- result.try(option.to_result(found, Unauthorized))
  use event_key <- result.try(
    passes(hook, master, event, now) |> option.to_result(Unauthorized),
  )
  use <- bool.guard(hook.paused, Error(TriggerPaused))
  use body <- result.try(
    bit_array.to_string(event.body) |> result.replace_error(NotText),
  )
  use <- bool.guard(string.contains(body, "\u{0}"), Error(NotText))
  use wanted <- result.try(
    wanted(hook.only, body) |> result.replace_error(NotJson),
  )
  use <- bool.guard(!wanted, Ok(Ignored))
  use <- bool.guard(hook.waiting >= waiting_limit, Error(TooMany))
  let #(name, repeat_within) = case hook.check {
    // Its key is new each time, and only the body and the time tell a repeat.
    domain.Token(..) -> #(
      <<event_key:bits, int.to_string(now):utf8>>,
      repeat_seconds,
    )
    domain.Standard | domain.Signed(..) -> #(event_key, 0)
  }
  postgres.add(
    transaction,
    event.trigger_id,
    slot(name),
    now,
    body,
    repeat_within,
  )
  |> result.map_error(NotStored)
  |> result.map(fn(added) {
    case added {
      True -> Accepted
      False -> Repeated
    }
  })
}

/// Whether the trigger starts a run for this body. A body without the field is
/// not one of the wanted events.
fn wanted(only: Option(Only), body: String) -> Result(Bool, json.DecodeError) {
  case only {
    None -> Ok(True)
    Some(Only(field:, values:)) -> {
      use parsed <- result.map(json.parse(body, decode.dynamic))
      case decode.run(parsed, decode.at(string.split(field, "."), scalar())) {
        Ok(found) -> list.contains(values, found)
        Error(_) -> False
      }
    }
  }
}

/// A text as it is, a whole number or a truth value as JSON writes it.
fn scalar() -> Decoder(String) {
  decode.one_of(decode.string, [
    decode.map(decode.int, int.to_string),
    decode.map(decode.bool, fn(value) {
      case value {
        True -> "true"
        False -> "false"
      }
    }),
  ])
}

/// What makes the event one and the same, if it passes the check.
fn passes(
  hook: Hook,
  master: String,
  event: Event,
  now: Int,
) -> Option(BitArray) {
  let header = fn(name) { list.key_find(event.headers, name) }
  let shown = secret(master, hook.salt)
  case hook.check {
    domain.Standard -> standard(master, hook.salt, event, now)
    domain.Signed(header: name) -> {
      use given <- option.then(header(name) |> option.from_result)
      let expected =
        crypto.hmac(event.body, crypto.Sha256, <<shown:utf8>>)
        |> bit_array.base16_encode
        |> string.lowercase
      let given = case string.lowercase(given) {
        "sha256=" <> rest -> rest
        rest -> rest
      }
      // Nothing but the body is signed, so only the body names the event.
      same(given, expected, event.body)
    }
    domain.Token(header: name) -> {
      use given <- option.then(header(name) |> option.from_result)
      same(given, shown, event.body)
    }
  }
}

/// Standard Webhooks: `v1,` and the base64 HMAC of `id.time.body`, several of
/// them while a secret changes.
fn standard(
  master: String,
  salt: String,
  event: Event,
  now: Int,
) -> Option(BitArray) {
  let header = fn(name) {
    list.key_find(event.headers, name) |> option.from_result
  }
  use id <- option.then(header("webhook-id"))
  use time <- option.then(header("webhook-timestamp"))
  use signatures <- option.then(header("webhook-signature"))
  use sent_at <- option.then(int.parse(time) |> option.from_result)
  use <- bool.guard(
    id == "" || int.absolute_value(now - sent_at) > tolerance_seconds,
    None,
  )
  let signed = <<id:utf8, ".":utf8, time:utf8, ".":utf8, event.body:bits>>
  let expected =
    "v1,"
    <> bit_array.base64_encode(
      crypto.hmac(signed, crypto.Sha256, key(master, salt)),
      True,
    )
  case
    list.any(string.split(signatures, " "), fn(given) {
      crypto.secure_compare(<<given:utf8>>, <<expected:utf8>>)
    })
  {
    True -> Some(<<id:utf8>>)
    False -> None
  }
}

fn same(given: String, expected: String, body: BitArray) -> Option(BitArray) {
  case crypto.secure_compare(<<given:utf8>>, <<expected:utf8>>) {
    True -> Some(body)
    False -> None
  }
}

/// A number for the key of the run: 62 bits of the digest.
fn slot(event_key: BitArray) -> Int {
  case crypto.hash(crypto.Sha256, event_key) {
    <<number:size(62), _:bits>> -> number
    _ -> 0
  }
}

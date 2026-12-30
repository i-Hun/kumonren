//// The control secret: no key, token or text of a person gets into the action
//// log.

import gleam/bit_array
import gleam/crypto
import gleam/json
import gleam/list
import gleam/option.{None}
import gleam/string
import hub/access
import hub/action_log_support
import hub/api_session_support
import hub/send_support
import hub/support
import people
import wisp

/// Every distinct text below must stay out of every column of the log.
pub fn no_secret_and_no_text_of_a_person_gets_into_the_log_test() -> Nil {
  let canary = fn(what) { "canary-" <> what <> "-" <> random() }
  let message = canary("message")
  let name = canary("conversation")
  let company_name = canary("company-conversation")
  let token = canary("token")
  let text = canary("send-text")
  let result = canary("send-result")
  let display = canary("display-name") <> " canary-mail@example.org"
  let subject = canary("subject")
  use hub <- send_support.hub(Ok(result))
  let context = hub.context

  let word = people.Confirmed(subject:, name: display, refresh_token: None)
  let provider =
    people.custom_provider(
      issuer: "https://login.example",
      fresh_seconds: 300,
      grant_secret: "a secret of the tests",
      grant_url: fn(_, _) { Ok("https://login.example") },
      sign_in_url: fn(_) { Ok("https://login.example") },
      exchange: fn(_, _) { Ok(word) },
      refresh: fn(_, _) { Ok(word) },
    )
  let attempt = people.new_attempt()
  let store = people.postgres(hub.database)
  let assert Ok(signed_in) =
    people.sign_in_company(
      store,
      provider,
      door: people.Everybody(first_administrator: None),
      attempt:,
      state: people.attempt_state(attempt),
      code: "code",
      open: fn(_, start) { start(store, False) },
    )
  let _ =
    access.open_conversation(context, signed_in.person, company_name, fn(_) {
      wisp.ok()
    })
  let _ =
    access.require_conversation(context, signed_in.person, name, fn(_) {
      wisp.ok()
    })
  let assert Ok(Nil) =
    people.sign_out(people.postgres(hub.database), cookie: signed_in.cookie)
  let assert #(202, _) = support.message(context, name, message)
  let assert #(200, _) = support.read(context, name)
  let assert #(401, _) =
    support.send(context, api_session_support.sign_in_request(token))
  let assert #(401, _) =
    support.send(
      context,
      support.post("/api/v1/sessions/" <> name <> "/messages", token, "k", []),
    )
  let cookie = api_session_support.sign_in_and_out(context)

  let session = canary("send-session")
  let turn = support.claimed(context, session)
  let arguments = json.object([#("text", json.string(text))]) |> json.to_string
  let assert #(200, _) = send_support.send(context, turn, "c1", arguments)
  let assert #(200, _) = send_support.wait(context, turn)
  let assert [card] = send_support.cards(context, session)
  let assert #(200, _) =
    send_support.answer(context, session, turn.id, card, "approve")
  let turn = send_support.resume(context, session)
  assert send_support.content(send_support.send(context, turn, "c1", arguments))
    == result

  let log = string.inspect(action_log_support.after(hub.database, 0))
  // The log was written during all of this.
  assert string.contains(log, card.id)
  assert string.contains(log, signed_in.person.id)
  let assert Ok(#(_, cookie_value)) = string.split_once(cookie, "=")
  list.each(
    [
      message, name, company_name, token, text, result, display, subject,
      session, "canary-mail", support.access_token, support.engine_token,
      turn.token, signed_in.cookie, cookie_value,
    ],
    fn(secret) {
      assert !string.contains(log, secret)
    },
  )
}

fn random() -> String {
  crypto.strong_random_bytes(8) |> bit_array.base16_encode
}

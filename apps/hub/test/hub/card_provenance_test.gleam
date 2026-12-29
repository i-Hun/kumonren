//// First-party chat goes through the authenticated route and the inbox.

import gleam/http
import gleam/json
import gleam/option.{None, Some}
import gleam/string
import hub/access
import hub/api_session_support as browser
import hub/delegation_support as turns
import hub/message_intake
import hub/support
import people
import session_activity
import sessions
import wisp/simulate

pub fn retry_never_upgrades_the_provenance_of_an_existing_message_test() -> Nil {
  use db <- support.with_database
  let context = support.with_sandboxes(support.hub(db, None))
  support.drain(context)
  let signed_in = browser.sign_in(context)
  let name = support.fresh("chat")
  let marker = support.fresh("inert-message")
  let path = "/api/v1/sessions/" <> name <> "/messages"
  let raw =
    support.post(path, support.access_token, "original", [
      #("text", json.string(marker)),
    ])
  let as_browser = fn(request) {
    browser.with_cookie(request, signed_in.cookie)
    |> browser.with_key(signed_in.form_key)
  }
  let assert #(202, _) = support.send(context, raw)
  let assert #(202, _) = support.send(context, as_browser(raw))
  let #(turn, _) = turns.take(context, marker)
  let assert Ok(Some(before)) = session_activity.latest_input(db, turn.id)
  assert before.author == None
  let typed = "New words, typed in the browser."
  let fresh = support.post(path, "", "fresh", [#("text", json.string(typed))])
  let assert #(202, _) = support.send(context, as_browser(fresh))
  let assert Ok(Some(input)) = session_activity.latest_input(db, turn.id)
  assert input
    == session_activity.Input(Some(people.local_user.id), typed, True)
  let assert Ok(id) =
    access.existing_conversation(context, people.local_user.id, name)
  let accept = context.accept_with_choice
  let assert Ok(sessions.Accepted(_)) =
    accept(
      id,
      "inert-wake",
      "Automated input",
      people.local_user.id,
      message_intake.Automation(message_intake.Operator),
    )
  let assert #(202, _) = support.send(context, as_browser(fresh))
  let assert Ok(Some(after)) = session_activity.latest_input(db, turn.id)
  assert after.author == None
  support.drain(context)
}

pub fn provenance_covers_only_the_typed_text_of_an_attachment_message_test() -> Nil {
  use db <- support.with_database
  let context = support.with_sandboxes(support.hub(db, None))
  support.drain(context)
  let signed_in = browser.sign_in(context)
  let person_id = people.local_user.id
  let name = support.fresh("chat")
  let path = "/api/v1/sessions/" <> name
  let marker = support.fresh("inert-file")
  let upload =
    browser.ask(signed_in, http.Post, path <> "/files?name=" <> marker)
    |> browser.with_key(signed_in.form_key)
    |> simulate.bit_array_body(<<1, 2>>)
  let assert #(200, uploaded) = support.send(context, upload)
  let file = support.text_of(uploaded, "id")
  let send = fn(key, text) {
    support.post(path <> "/messages", "", key, [
      #("text", json.string(text)),
      #("files", json.array([file], json.string)),
    ])
    |> browser.with_cookie(signed_in.cookie)
    |> browser.with_key(signed_in.form_key)
    |> support.send(context, _)
  }
  let assert #(202, _) = send("file-only", string.repeat(" ", 256))
  let #(turn, _) = turns.take(context, marker)
  let assert Ok(Some(blank)) = session_activity.latest_input(db, turn.id)
  assert blank == session_activity.Input(Some(person_id), "", True)
  let typed = "Look at the café."
  let assert #(202, _) = send("typed", typed)
  let assert Ok(Some(message)) = session_activity.latest_input(db, turn.id)
  assert message == session_activity.Input(Some(person_id), typed, True)
  support.drain(context)
}

pub fn a_correction_requeued_on_stop_is_no_longer_in_its_original_turn_test() -> Nil {
  use db <- support.with_database
  let context = support.with_sandboxes(support.hub(db, None))
  support.drain(context)
  let signed_in = browser.sign_in(context)
  let name = support.fresh("chat")
  let marker = support.fresh("inert-opening")
  let send = fn(key, text) {
    support.post("/api/v1/sessions/" <> name <> "/messages", "", key, [
      #("text", json.string(text)),
    ])
    |> browser.with_cookie(signed_in.cookie)
    |> browser.with_key(signed_in.form_key)
    |> support.send(context, _)
  }
  let assert #(202, _) = send("opening", marker)
  let #(old, _) = turns.take(context, marker)
  let correction = support.fresh("inert-correction")
  let assert #(202, _) = send("correction", correction)
  let assert Ok(Some(typed)) = session_activity.latest_input(db, old.id)
  assert typed.in_turn
  let assert Ok(_) =
    sessions.stop_turn(context.turns, session_id: name, turn_id: old.id)
  let assert #(200, _) =
    support.call(context, old, old.token, "stopped", "stopped", [])
  let #(next, _) = turns.take(context, correction)
  assert next.id != old.id
  let assert Ok(Some(requeued)) = session_activity.latest_input(db, next.id)
  assert requeued == session_activity.Input(typed.author, correction, False)
  support.drain(context)
}

pub fn retrying_a_completed_chat_does_not_attest_the_copied_input_test() -> Nil {
  use db <- support.with_database
  let context = support.with_sandboxes(support.hub(db, None))
  support.drain(context)
  let signed_in = browser.sign_in(context)
  let name = support.fresh("chat")
  let marker = support.fresh("inert-message")
  let first =
    browser.message(signed_in, name, marker)
    |> browser.with_key(signed_in.form_key)
  let assert #(202, _) = support.send(context, first)
  let #(original, _) = turns.take(context, marker)
  let assert Ok(Some(input)) = session_activity.latest_input(db, original.id)
  assert input.author == Some(people.local_user.id)
  turns.finish(context, original, "An inert answer")
  let retry =
    support.post("/api/v1/sessions/" <> name <> "/retry", "", "retry", [])
    |> browser.with_cookie(signed_in.cookie)
    |> browser.with_key(signed_in.form_key)
  let assert #(202, _) = support.send(context, retry)
  let #(retried, _) = turns.take(context, marker)
  let assert Ok(Some(input)) = session_activity.latest_input(db, retried.id)
  assert input == session_activity.Input(None, "", True)
  let assert Ok(Some(old)) = session_activity.latest_input(db, original.id)
  assert !old.in_turn
  turns.finish(context, retried, "Retried")
}

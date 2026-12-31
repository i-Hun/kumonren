//// Only the claimed opening, not the conversation's newest input, can authorize a switch.

import gleam/dynamic/decode
import gleam/http
import gleam/json
import gleam/option.{type Option, None, Some}
import gleam/regexp
import gleam/time/timestamp
import hub/access
import hub/api_session_support as browser
import hub/company_people
import hub/context.{type Context}
import hub/delegation_support as turns
import hub/message_intake
import hub/support
import hub/trigger_loop
import people
import sessions
import triggers
import wisp/simulate

fn worktree(
  claim: String,
) -> Result(Option(#(String, Option(String))), json.DecodeError) {
  json.parse(
    claim,
    decode.optional_field(
      "worktree",
      None,
      {
        use key <- decode.field("conversation", decode.string)
        use command <- decode.field("command", decode.optional(decode.string))
        decode.success(Some(#(key, command)))
      },
      decode.success,
    ),
  )
}

fn send(
  context: Context,
  signed_in: browser.Browser,
  name: String,
  key: String,
  text: String,
  files: List(String),
) -> Nil {
  let assert #(202, _) =
    support.post("/api/v1/sessions/" <> name <> "/messages", "", key, [
      #("text", json.string(text)),
      #("files", json.array(files, json.string)),
    ])
    |> browser.with_cookie(signed_in.cookie)
    |> browser.with_key(signed_in.form_key)
    |> support.send(context, _)
  Nil
}

pub fn main() -> Nil {
  claim_replay_uses_its_original_opening_even_after_a_correction_test()
  an_api_replay_and_an_attached_file_never_authorize_a_command_test()
  first_party_commands_are_explicit_even_without_a_sandbox_test()
  parallel_conversations_have_separate_keys_even_when_main_is_busy_test()
  scripted_automation_keeps_the_conversations_key_without_a_command_test()
  automation_and_a_different_author_cannot_authorize_a_command_test()
}

pub fn claim_replay_uses_its_original_opening_even_after_a_correction_test() -> Nil {
  use db <- support.with_database
  let context = support.with_sandboxes(support.hub(db, None))
  support.drain(context)
  let signed_in = browser.sign_in(context)
  let name = support.fresh("worktree")
  let command = "/worktree off"
  send(context, signed_in, name, "opening", command, [])
  let #(old, claim) = turns.take(context, command)
  let assert Ok(Some(#(key, Some(got)))) = worktree(claim)
  assert got == command
  let assert Ok(pattern) = regexp.from_string("^[0-9a-f]{64}$")
  assert regexp.check(pattern, key)

  let correction = "/worktree " <> support.fresh("correction")
  send(context, signed_in, name, "correction", correction, [])
  let assert #(200, replayed) = support.claim(context, old.claim_key)
  assert worktree(replayed) == Ok(Some(#(key, Some(command))))
  let assert Ok(_) =
    sessions.stop_turn(context.turns, session_id: name, turn_id: old.id)
  let assert #(200, _) =
    support.call(context, old, old.token, "stopped", "stopped", [])
  let #(next, claim) = turns.take(context, correction)
  assert next.id != old.id
  assert worktree(claim) == Ok(Some(#(key, None)))
  turns.finish(context, next, "Done")
}

pub fn an_api_replay_and_an_attached_file_never_authorize_a_command_test() -> Nil {
  use db <- support.with_database
  let context = support.with_sandboxes(support.hub(db, None))
  support.drain(context)
  let signed_in = browser.sign_in(context)
  let name = support.fresh("worktree")
  let path = "/api/v1/sessions/" <> name
  let command = "/worktree off"
  let assert #(202, _) =
    support.post(path <> "/messages", support.access_token, "original", [
      #("text", json.string(command)),
    ])
    |> support.send(context, _)
  send(context, signed_in, name, "original", command, [])
  let #(original, claim) = turns.take(context, command)
  let assert Ok(Some(#(key, None))) = worktree(claim)
  turns.finish(context, original, "Done")

  let upload =
    browser.ask(signed_in, http.Post, path <> "/files?name=note.txt")
    |> browser.with_key(signed_in.form_key)
    |> simulate.bit_array_body(<<1, 2>>)
  let assert #(200, uploaded) = support.send(context, upload)
  send(context, signed_in, name, "attached", command, [
    support.text_of(uploaded, "id"),
  ])
  let #(attached, claim) = turns.take(context, command)
  assert worktree(claim) == Ok(Some(#(key, None)))
  turns.finish(context, attached, "Done")
}

pub fn first_party_commands_are_explicit_even_without_a_sandbox_test() -> Nil {
  use db <- support.with_database
  let context = support.hub(db, None)
  support.drain(context)
  let signed_in = browser.sign_in(context)
  let name = support.fresh("worktree")
  let command = "/worktree\tbad input"
  send(context, signed_in, name, "command", command, [])
  let #(turn, claim) = turns.take(context, command)
  let assert Ok(Some(#(key, Some(got)))) = worktree(claim)
  assert got == command
  assert json.parse(
      claim,
      decode.field("sandbox", decode.optional(decode.string), decode.success),
    )
    == Ok(None)
  turns.finish(context, turn, "Done")

  let not_command = "/worktree-other or use /worktree off"
  send(context, signed_in, name, "not-command", not_command, [])
  let #(later, claim) = turns.take(context, not_command)
  assert worktree(claim) == Ok(Some(#(key, None)))
  turns.finish(context, later, "Done")
}

pub fn parallel_conversations_have_separate_keys_even_when_main_is_busy_test() -> Nil {
  use db <- support.with_database
  let context = support.with_sandboxes(support.hub(db, None))
  support.drain(context)
  let signed_in = browser.sign_in(context)
  let marker = support.fresh("hold-main")
  send(context, signed_in, support.fresh("chat"), "warm", marker, [])
  let #(holding, claim) = turns.take(context, marker)
  let assert Ok(Some(#(first, None))) = worktree(claim)
  let command = "/worktree off"
  send(context, signed_in, support.fresh("chat"), "switch", command, [])
  let #(switch, claim) = turns.take(context, command)
  assert json.parse(claim, decode.at(["sandbox", "home"], decode.string))
    == Ok("main_busy")
  let assert Ok(Some(#(second, Some(got)))) = worktree(claim)
  assert got == command
  assert second != first
  turns.finish(context, switch, "Done")
  turns.finish(context, holding, "Done")
}

pub fn scripted_automation_keeps_the_conversations_key_without_a_command_test() -> Nil {
  use db <- support.with_database
  let context = support.with_sandboxes(support.hub(db, None))
  support.drain(context)
  let signed_in = browser.sign_in(context)
  let name = support.fresh("chat")
  let marker = support.fresh("opening")
  send(context, signed_in, name, "open", marker, [])
  let #(opening, claim) = turns.take(context, marker)
  let assert Ok(Some(#(key, None))) = worktree(claim)
  turns.finish(context, opening, "Done")

  let trigger_name = support.fresh("scripted")
  let script = "./check-disk"
  let #(now, _) =
    timestamp.system_time() |> timestamp.to_unix_seconds_and_nanoseconds
  let draft =
    triggers.draft(
      None,
      trigger_name,
      "/worktree off",
      Some(name),
      triggers.once(now - 5),
      Some(script),
      triggers.kept,
    )
  let assert Ok(_) =
    triggers.create(db, person_id: people.local_user.id, draft:, now: now - 9)
  trigger_loop.pass(context, now:)

  let #(automated, claim) = turns.take(context, trigger_name)
  turns.finish(context, automated, "Done")
  assert json.parse(claim, decode.at(["script", "command"], decode.string))
    == Ok(script)
  assert worktree(claim) == Ok(Some(#(key, None)))
}

pub fn automation_and_a_different_author_cannot_authorize_a_command_test() -> Nil {
  use db <- support.with_database
  let context = support.with_sandboxes(support.hub(db, None))
  support.drain(context)
  let person = people.local_user.id
  let name = support.fresh("chat")
  let signed_in = browser.sign_in(context)
  let marker = support.fresh("opening")
  send(context, signed_in, name, "open", marker, [])
  let #(opening, claim) = turns.take(context, marker)
  let assert Ok(Some(#(key, None))) = worktree(claim)
  turns.finish(context, opening, "Done")

  let assert Ok(session) = access.existing_conversation(context, person, name)
  let accept = context.accept_with_choice
  let command = "/worktree off"
  let assert Ok(sessions.Accepted(_)) =
    accept(
      session,
      "auto",
      command,
      person,
      message_intake.Automation(message_intake.Operator),
    )
  let #(automated, claim) = turns.take(context, command)
  assert worktree(claim) == Ok(Some(#(key, None)))
  turns.finish(context, automated, "Done")

  let author = company_people.someone(db, support.fresh("writer"))
  let other =
    message_intake.Private(author.id, name, command, first_party: True)
  let choice =
    message_intake.Choice(message_intake.Interactive(None), None, Some(other))
  let assert Ok(sessions.Accepted(_)) =
    accept(session, "other", command, person, choice)
  let #(wrong_author, claim) = turns.take(context, command)
  assert worktree(claim) == Ok(Some(#(key, None)))
  turns.finish(context, wrong_author, "Done")
}

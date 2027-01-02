//// An address that nobody has shown, in a conversation that a key of a person
//// pays for: it follows what that person asks about.

import api_keys
import audit
import autonomy_store
import exception
import gleam/dict
import gleam/json
import gleam/string
import hub/action_log_support as log
import hub/autonomy
import hub/key_support
import hub/mcp/tools_support.{type Hub, Says}
import hub/send_record
import hub/send_support
import hub/support.{type Turn}
import person_autonomy
import pog
import storage

const unshown = "https://docs.example/json.html"

const arguments = "{\"url\":\"https://docs.example/json.html\"}"

const page = "A page."

/// `find` opens an address and needs no yes.
fn hub(run: fn(Hub) -> Nil) -> Nil {
  let answer =
    "\"result\":{\"content\":[{\"type\":\"text\",\"text\":\"" <> page <> "\"}]}"
  use hub <- tools_support.hub_at(autonomy.Full, Says(answer), fn(_) { Nil })
  tools_support.text("allow")
  |> string.replace(
    "{\"type\":\"object\"}",
    "{\"type\":\"object\",\"properties\":{\"url\":{\"type\":\"string\"}}}",
  )
  |> string.replace(
    "\"description\":\"Finds a customer\"",
    "\"description\":\"Reads a page\",\"opens\":\"url\"",
  )
  |> tools_support.publish(hub, _)
  run(hub)
}

/// A turn of a new conversation that a key of the local person pays for.
fn paid(hub: Hub, run: fn(String, Turn) -> Nil) -> Nil {
  let key = key_support.key(hub.context, "local")
  use <- exception.defer(fn() { key_support.revoke(hub.context, key) })
  let #(session, turn) = send_support.claimed(hub.context)
  let assert Ok(Nil) =
    api_keys.keep_session(hub.database, session_id: session, key_id: key.id)
  run(session, turn)
}

pub fn a_program_opens_a_new_address_and_it_is_written_down_test() -> Nil {
  use hub <- hub
  use _, turn <- paid(hub)
  let before = log.mark(hub.database)
  assert tools_support.call(hub, turn, "c1", "find", arguments)
    |> send_support.content
    == page
  assert tools_support.sends(hub) == 1
  let assert [entry] =
    log.named(log.after(hub.database, before), "mcp.new_address")
    |> log.targeting(send_record.request_id(turn.id, "c1"))
  assert entry.action.outcome == audit.Allowed
  assert dict.get(entry.action.facts, "tool")
    == Ok(audit.Code(hub.server <> "/find"))
}

pub fn a_program_of_a_person_in_limited_mode_waits_for_a_new_address_test() -> Nil {
  use hub <- hub
  let choose = fn(mode) {
    write(hub.database, autonomy_store.choose_mode(_, "local", mode))
  }
  choose(person_autonomy.Limited)
  use <- exception.defer(fn() { choose(person_autonomy.default_mode) })
  waits(hub)
}

pub fn a_program_of_a_person_asked_about_sends_waits_for_a_new_address_test() -> Nil {
  use hub <- hub
  write(hub.database, autonomy_store.set_aspect(
    _,
    "local",
    person_autonomy.Unlimited,
    person_autonomy.Send,
    person_autonomy.AskMe,
  ))
  use <- exception.defer(fn() {
    write(hub.database, autonomy_store.reset(_, "local"))
  })
  waits(hub)
}

fn waits(hub: Hub) -> Nil {
  use session, turn <- paid(hub)
  assert string.contains(
    described(hub, turn),
    "The person is asked about any other address.",
  )
  assert tools_support.call(hub, turn, "c1", "find", arguments)
    == send_support.waiting
  assert tools_support.sends(hub) == 0
  let assert #(200, _) = send_support.wait(hub.context, turn)
  let assert [card] = send_support.cards(hub.context, session)
  assert string.contains(string.inspect(card), unshown)
}

fn described(hub: Hub, turn: Turn) -> String {
  tools_support.ask(hub, turn, "q", "describe_tool", [
    #("tool", json.to_string(json.string(hub.server <> "/find"))),
  ])
  |> send_support.content
}

fn write(
  database: pog.Connection,
  change: fn(pog.Connection) -> Result(Nil, autonomy_store.Refusal),
) -> Nil {
  let assert Ok(Nil) = {
    use tx <- storage.transaction(database, autonomy_store.NotStored)
    change(tx)
  }
  Nil
}

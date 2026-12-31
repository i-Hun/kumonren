import gleam/bit_array
import gleam/crypto
import gleam/http.{Get}
import gleam/list
import gleam/option.{None}
import hub/access
import hub/action_log_support as log
import hub/company_people
import hub/context
import hub/read_record
import hub/support
import read_log
import wisp
import wisp/simulate

fn get(hub: context.Context, path: String) -> Int {
  simulate.request(Get, path)
  |> simulate.header("authorization", "Bearer " <> support.access_token)
  |> support.send(hub, _)
  |> fn(answer) { answer.0 }
}

pub fn a_read_of_private_data_is_recorded_once_an_hour_test() -> Nil {
  use database <- support.with_database
  let hub = context.build(database, support.configuration(), None)
  let after = log.mark(database)
  let reads = fn() {
    log.after(database, after)
    |> log.named(read_log.name)
    |> list.map(fn(entry) { entry.action.target })
  }
  assert get(hub, "/api/v1/instructions") == 200
  let first = reads()
  // Another test may have read it within the hour.
  assert list.length(first) <= 1
  assert get(hub, "/api/v1/instructions") == 200
  assert reads() == first
  assert read_log.recorded(database, "local", "instructions") == Ok(True)
  // What is not private, and what gave nothing, leaves no entry.
  assert get(hub, "/api/v1/me") == 200
  assert get(hub, "/api/v1/wiki/pages/nothing-here") != 200
  assert reads() == first
}

pub fn a_conversation_is_never_named_in_the_log_by_its_name_test() -> Nil {
  use database <- support.with_database
  let hub = context.build(database, support.configuration(), None)
  let name = "salary-" <> bit_array.base16_encode(crypto.strong_random_bytes(4))
  let assert #(202, _) = support.message(hub, name, "hello")
  assert get(hub, "/api/v1/sessions/" <> name) == 200
  assert read_log.recorded(database, "local", "sessions") == Ok(True)
  assert read_log.recorded(database, "local", "sessions/" <> name) == Ok(False)
  // Somebody of the company: the conversation has an id of its own.
  let person = company_people.someone(database, "reader-" <> name)
  let _ = access.open_conversation(hub, person, name, fn(_) { wisp.ok() })
  let assert Ok(id) = hub.conversations.find(person.id, name)
  assert id != name
  assert read_record.target(hub, person.id, ["sessions", name, "messages"])
    == "sessions/" <> id <> "/messages"
  assert read_record.target(hub, person.id, ["sessions", "no-such-one"])
    == "sessions"
}

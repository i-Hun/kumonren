import audit
import gleam/bit_array
import gleam/crypto
import gleam/http.{Get}
import gleam/list
import gleam/option.{None}
import gleam/string
import hub/action_log_support as log
import hub/context
import hub/read_record
import hub/record
import hub/support
import read_log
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
  assert read_log.recorded(database, "local", "instructions", []) == Ok(True)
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
  let named = "sessions/" <> name
  assert read_log.recorded(database, "local", named, []) == Ok(False)
  // Reading it opens it once an hour too, however often a page asks.
  let mark = log.mark(database)
  assert get(hub, "/api/v1/sessions/" <> name) == 200
  assert get(hub, "/api/v1/sessions/" <> name <> "/files") == 200
  let target = record.session_target("local", name)
  let opened = fn() {
    log.after(database, mark)
    |> log.targeting(target)
    |> log.named(read_log.access)
    |> list.length
  }
  assert opened() == 0
  // A stop is an entry each time.
  let path = "/api/v1/sessions/" <> name <> "/turns/none/stop"
  let stop = fn() { support.post(path, support.access_token, "", []) }
  let assert #(404, _) = support.send(hub, stop())
  let assert #(404, _) = support.send(hub, stop())
  assert opened() == 2
  // The other entries name it by the same digest.
  let digest = record.session_target("local", name) |> string.drop_start(8)
  let target = "sessions/" <> digest
  assert read_log.recorded(database, "local", target, []) == Ok(True)
}

pub fn an_address_that_is_no_code_keeps_what_fits_test() -> Nil {
  let long = string.repeat("a", 90)
  let of_team = fn(team) {
    read_record.target(["teams", team, "board", long, "files", long])
  }
  let one = of_team("one")
  assert string.starts_with(one, "teams/one/board/sha256:")
  assert audit.is_code(one)
  assert one != of_team("two")
  assert string.starts_with(read_record.target(["wiki", "ж"]), "wiki/sha256:")
}

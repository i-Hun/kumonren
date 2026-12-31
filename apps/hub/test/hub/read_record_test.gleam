import gleam/http.{Get}
import gleam/list
import gleam/option.{None}
import hub/action_log_support as log
import hub/context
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
  assert read_log.recorded(database, "local", "instructions") == Ok(True)
  // What is not private, and what gave nothing, leaves no entry.
  assert get(hub, "/api/v1/me") == 200
  assert get(hub, "/api/v1/wiki/pages/nothing-here") != 200
  assert reads() == first
}

//// The lines of a plan go one at a time, on a real PostgreSQL.

import envoy
import gleam/erlang/process
import gleam/int
import gleam/string
import mcp_calls
import mcp_calls/keep_plan/handler
import mcp_calls/ports
import mcp_plans.{Free, Go, Stopped}
import pog
import storage

fn with_database(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) = storage.pool(process.new_name("test_pool"), url, 5)
  let assert Ok(started) = pog.start(config)
  run(started.data)
  process.send_exit(started.pid)
}

const save = "{\"tool\":\"code/save\",\"arguments\":{}}"

const look =
  "{\"tool\":\"code/tests\",\"arguments\":{},\"expect\":{\"/status\":\"good\"}}"

const send =
  "{\"tool\":\"chat/send\",\"arguments\":{\"text\":\"see LINK\"},\"with\":{\"LINK\":\"1/url\"}}"

/// A plan of these three lines, `next` and `finish`.
fn planned(
  run: fn(
    fn(Int, String) -> Result(mcp_plans.NextLine, mcp_calls.Refusal),
    fn(Int, String, String) ->
      Result(Result(Nil, mcp_plans.Unmet), mcp_calls.Refusal),
  ) -> Nil,
) -> Nil {
  use db <- with_database
  let turn_id = "turn-" <> int.to_string(int.random(1_000_000_000))
  let list_id = "c/1"
  let assert Ok(lines) =
    mcp_plans.read_lines(string.join([save, look, send], "\n"))
  assert mcp_plans.keep_plan(db, turn_id:, list_id:, lines:) == Ok(Nil)
  run(
    fn(number, text) {
      mcp_plans.next_line(db, turn_id:, list_id:, number:, text:)
    },
    fn(number, text, answer) {
      mcp_plans.finish_line(db, turn_id:, list_id:, number:, text:, answer:)
    },
  )
}

const too_early = Ok(Stopped("the call before it did not succeed"))

pub fn a_line_waits_for_the_one_before_it_test() -> Nil {
  use next, finish <- planned
  assert next(1, save) == Ok(Go("{}"))
  assert next(2, look) == too_early
  assert next(3, send) == too_early
  assert finish(1, save, "{\"url\":\"http://x/1\"}") == Ok(Ok(Nil))
  assert next(2, look) == Ok(Go("{}"))
  assert next(3, send) == too_early
  assert finish(2, look, "{\"status\":\"good\"}") == Ok(Ok(Nil))
  assert next(3, send) == Ok(Go("{\"text\":\"see http://x/1\"}"))
  // A repeat, and an answer that comes after the first one, change nothing.
  assert finish(1, save, "{\"url\":\"http://y/2\"}") == Ok(Ok(Nil))
  assert next(3, send) == Ok(Go("{\"text\":\"see http://x/1\"}"))
}

pub fn a_failed_check_ends_the_plan_test() -> Nil {
  use next, finish <- planned
  let assert Ok(Ok(Nil)) = finish(1, save, "{\"url\":\"http://x/1\"}")
  let assert Ok(Error(unmet)) = finish(2, look, "{\"status\":\"bad\"}")
  assert mcp_plans.unmet_to_string(unmet)
    == "/status is \"bad\" and not \"good\""
  let assert Ok(Error(unmet)) = finish(2, look, "bad")
  assert mcp_plans.unmet_to_string(unmet)
    == "/status is not there or no simple value. Expected \"good\""
  assert next(3, send) == too_early
}

pub fn a_value_that_is_not_there_stops_the_line_test() -> Nil {
  use next, finish <- planned
  let assert Ok(Ok(Nil)) = finish(1, save, "saved")
  let assert Ok(Ok(Nil)) = finish(2, look, "{\"status\":\"good\"}")
  assert next(3, send)
    == Ok(Stopped("the answer to 1 has no short value for LINK"))
}

pub fn only_the_line_of_the_plan_goes_test() -> Nil {
  use next, _ <- planned
  assert next(1, send)
    == Ok(Stopped("the file has changed since the plan was made"))
  assert next(1, "{")
    == Ok(Stopped("the file has changed since the plan was made"))
  // A call that no plan knows is free.
  assert next(4, send) == Ok(Free)
}

pub fn a_store_that_is_away_lets_nothing_go_test() -> Nil {
  let steps =
    ports.Steps(
      keep: fn(_, _, _) { Error(ports.StoreUnavailable) },
      find: fn(_, _, _) { Error(ports.StoreUnavailable) },
      values: fn(_, _, _) { Error(ports.StoreUnavailable) },
      finish: fn(_, _, _, _) { Error(ports.StoreUnavailable) },
    )
  let place = handler.Place("t", "c", 1)
  assert handler.next(steps, place, save) == Error(ports.StoreUnavailable)
  assert handler.finish(steps, place, save, "") == Error(ports.StoreUnavailable)
}

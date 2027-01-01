//// The lines of a plan go one at a time, on a real PostgreSQL.

import envoy
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import mcp_calls
import mcp_plans.{
  Again, Answered, Done, Free, Go, Later, NoAnswer, NotAsExpected, Stopped,
}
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
    fn(Int, String, String) -> Result(mcp_plans.EndOfLine, mcp_calls.Refusal),
  ) -> Nil,
) -> Nil {
  use database <- with_database
  let turn_id = "turn-" <> int.to_string(int.random(1_000_000_000))
  let list_id = "c/1"
  let assert Ok(lines) =
    mcp_plans.read_lines(string.join([save, look, send], "\n"))
  assert mcp_plans.keep_plan(database, turn_id:, list_id:, lines:) == Ok(Nil)
  run(
    fn(number, text) {
      mcp_plans.next_line(database, turn_id:, list_id:, number:, text:)
    },
    fn(number, text, answer) {
      mcp_plans.finish_line(
        database,
        turn_id:,
        list_id:,
        number:,
        text:,
        look: None,
        answer: Answered(answer),
      )
    },
  )
}

const too_early = Ok(Stopped("the call before it did not succeed"))

pub fn a_line_waits_for_the_one_before_it_test() -> Nil {
  use next, finish <- planned
  assert next(1, save) == Ok(Go("{}", None))
  assert next(2, look) == too_early
  assert next(3, send) == too_early
  assert finish(1, save, "{\"url\":\"http://x/1\"}") == Ok(Done)
  assert next(2, look) == Ok(Go("{}", None))
  assert next(3, send) == too_early
  assert finish(2, look, "{\"status\":\"good\"}") == Ok(Done)
  assert next(3, send) == Ok(Go("{\"text\":\"see http://x/1\"}", None))
  // A repeat, and an answer that comes after the first one, change nothing.
  assert finish(1, save, "{\"url\":\"http://y/2\"}") == Ok(Done)
  assert next(3, send) == Ok(Go("{\"text\":\"see http://x/1\"}", None))
}

pub fn a_failed_check_ends_the_plan_test() -> Nil {
  use next, finish <- planned
  let assert Ok(Done) = finish(1, save, "{\"url\":\"http://x/1\"}")
  assert finish(2, look, "{\"status\":\"bad\"}")
    == Ok(NotAsExpected("/status is \"bad\" and not \"good\""))
  assert finish(2, look, "bad")
    == Ok(NotAsExpected(
      "/status is not there or no simple value. Expected \"good\"",
    ))
  assert next(3, send) == too_early
}

pub fn a_value_that_is_not_there_stops_the_line_test() -> Nil {
  use next, finish <- planned
  let assert Ok(Done) = finish(1, save, "saved")
  let assert Ok(Done) = finish(2, look, "{\"status\":\"good\"}")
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

const waits =
  "{\"tool\":\"code/tests\",\"arguments\":{},\"while\":{\"/status\":[\"running\"]},\"minutes\":5,\"expect\":{\"/status\":\"good\"}}"

const running = Answered("{\"status\":\"running\"}")

/// A plan of one line that waits. `hurry` moves the end of the minute, or of all
/// five, to now.
fn waiting(
  run: fn(
    fn() -> Result(mcp_plans.NextLine, mcp_calls.Refusal),
    fn(Int, mcp_plans.Answer) -> Result(mcp_plans.EndOfLine, mcp_calls.Refusal),
    fn(String) -> Nil,
    fn() -> Bool,
  ) -> Nil,
) -> Nil {
  use database <- with_database
  let turn_id = "turn-" <> int.to_string(int.random(1_000_000_000))
  let list_id = "c"
  let assert Ok(lines) = mcp_plans.read_lines(waits)
  assert mcp_plans.keep_plan(database, turn_id:, list_id:, lines:) == Ok(Nil)
  let number = 1
  let text = waits
  run(
    fn() { mcp_plans.next_line(database, turn_id:, list_id:, number:, text:) },
    fn(look, answer) {
      let look = Some(look)
      mcp_plans.finish_line(
        database,
        turn_id:,
        list_id:,
        number:,
        text:,
        look:,
        answer:,
      )
    },
    fn(column) {
      let assert Ok(_) =
        pog.query(
          "update mcp_calls.step set "
          <> column
          <> " = clock_timestamp() where turn_id = $1",
        )
        |> pog.parameter(pog.text(turn_id))
        |> pog.execute(database)
      Nil
    },
    fn() {
      let assert Ok(time) = mcp_plans.next_look(database, turn_id)
      time != None
    },
  )
}

pub fn a_line_looks_again_until_its_answer_is_another_test() -> Nil {
  use next, finish, hurry, is_due <- waiting
  assert next() == Ok(Go("{}", Some(0)))
  assert !is_due()
  assert finish(0, running) == Ok(Again)
  assert is_due()
  assert next() == Ok(Later)
  // A repeat of the first look does not count twice.
  assert finish(0, running) == Ok(Again)
  hurry("look_at")
  assert !is_due()
  assert next() == Ok(Go("{}", Some(1)))
  // One look without an answer ends nothing.
  assert finish(1, NoAnswer("lost")) == Ok(Again)
  hurry("look_at")
  assert next() == Ok(Go("{}", Some(2)))
  assert finish(2, Answered("{\"status\":\"good\"}")) == Ok(Done)
  assert !is_due()
}

pub fn a_wait_ends_with_its_minutes_test() -> Nil {
  use _, finish, hurry, is_due <- waiting
  assert finish(0, running) == Ok(Again)
  hurry("look_at")
  hurry("give_up_at")
  assert finish(1, running)
    == Ok(NotAsExpected("/status was still \"running\" after 5 minutes"))
  assert finish(1, NoAnswer("lost"))
    == Ok(NotAsExpected("there was no answer after 5 minutes"))
  assert !is_due()
}

/// The minutes are for all looks together.
pub fn another_look_does_not_move_the_end_test() -> Nil {
  use _, finish, hurry, _ <- waiting
  assert finish(0, running) == Ok(Again)
  hurry("give_up_at = interval '0.3 seconds' + clock_timestamp(), look_at")
  assert finish(1, running) == Ok(Again)
  process.sleep(400)
  hurry("look_at")
  let assert Ok(NotAsExpected(_)) = finish(2, running)
  Nil
}

pub fn after_a_wait_the_answer_is_checked_test() -> Nil {
  use _, finish, _, _ <- waiting
  assert finish(0, Answered("{\"status\":\"bad\"}"))
    == Ok(NotAsExpected("/status is \"bad\" and not \"good\""))
}

/// The records say how far a plan came, and only the first reason counts.
pub fn a_plan_is_told_as_it_was_carried_out_test() -> Nil {
  use database <- with_database
  let turn_id = "turn-" <> int.to_string(int.random(1_000_000_000))
  let keep = fn(list_id) {
    let assert Ok(lines) =
      mcp_plans.read_lines(string.join([save, look, send], "\n"))
    let assert Ok(Nil) =
      mcp_plans.keep_plan(database, turn_id:, list_id:, lines:)
    Nil
  }
  let finish = fn(list_id, number, text, answer) {
    mcp_plans.finish_line(
      database,
      turn_id:,
      list_id:,
      number:,
      text:,
      look: None,
      answer:,
    )
  }
  let ends = fn() {
    use records <- result.map(mcp_plans.plan_ends(database, [turn_id]))
    use #(turn, end) <- list.map(records)
    assert turn == turn_id
    #(end.list_id, mcp_plans.end_to_string(end))
  }
  let saved = Answered("{\"url\":\"http://x/1\"}")
  list.each(["whole", "half", "failed"], keep)
  let assert Ok(Done) = finish("whole", 1, save, saved)
  let assert Ok(Done) =
    finish("whole", 2, look, Answered("{\"status\":\"good\"}"))
  let assert Ok(Done) = finish("whole", 3, send, Answered("sent"))
  let assert Ok(Done) = finish("half", 1, save, saved)
  assert ends()
    == Ok([
      #("whole", "The plan was carried out: 3 of 3 calls."),
      #("half", "The plan ended after 1 of 3 calls."),
      #("failed", "The plan ended after 0 of 3 calls."),
    ])
  let assert Ok(Done) = finish("failed", 1, save, saved)
  assert finish("failed", 2, look, NoAnswer("no\nwork"))
    == Ok(NotAsExpected("no work"))
  let assert Ok(NotAsExpected(_)) = finish("failed", 2, look, NoAnswer("again"))
  assert ends() |> result.map(list.last)
    == Ok(
      Ok(#(
        "failed",
        "The plan ended at call 2 of 3, code/tests: no work. No later call was made.",
      )),
    )
}

pub fn an_unavailable_plan_lets_nothing_go_test() -> Nil {
  use database <- with_database
  let try_read = fn(read) {
    use transaction <- storage.transaction(database, fn(error) {
      mcp_calls.Broken("test transaction: " <> string.inspect(error))
    })
    let assert Ok(_) =
      pog.query("set local lock_timeout = '10ms'") |> pog.execute(transaction)
    read(transaction)
  }
  let answers = process.new_subject()
  let assert Ok(#(next, finish)) = {
    use locker <- storage.transaction(database, fn(error) { error })
    // Force a real retryable read failure without stopping the database.
    let assert Ok(_) =
      pog.query("lock table mcp_calls.step in access exclusive mode")
      |> pog.execute(locker)
    process.spawn(fn() {
      let turn_id = "t"
      let list_id = "c"
      let number = 1
      let text = save
      let next =
        try_read(fn(db) {
          mcp_plans.next_line(db, turn_id:, list_id:, number:, text:)
          |> result.replace(Nil)
        })
      let finish =
        try_read(fn(db) {
          mcp_plans.finish_line(
            db,
            turn_id:,
            list_id:,
            number:,
            text:,
            look: None,
            answer: Answered(""),
          )
          |> result.replace(Nil)
        })
      process.send(answers, #(next, finish))
    })
    let assert Ok(answer) = process.receive(answers, 1000)
    Ok(answer)
  }
  assert next == Error(mcp_calls.TryAgain)
  assert finish == Error(mcp_calls.TryAgain)
}

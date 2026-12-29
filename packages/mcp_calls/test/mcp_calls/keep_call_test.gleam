//// The record of a call without a question, on a real PostgreSQL.

import envoy
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import mcp_calls.{
  Closed, Finished, HeldBack, LetThrough, New, NotClosed, Reused, TooMany,
  Unfinished,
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

fn turn() -> String {
  "turn-" <> int.to_string(int.random(1_000_000_000))
}

fn start(
  database: pog.Connection,
  turn_id: String,
  call_id: String,
  tool: String,
  arguments: String,
  limit: Option(Int),
) -> Result(mcp_calls.Earlier, mcp_calls.Refusal) {
  mcp_calls.start_call(
    database,
    turn_id:,
    call_id:,
    tool:,
    arguments:,
    session_id: "session-of-" <> turn_id,
    plan: None,
    place: Some("https://server/mcp"),
    address: None,
    limit:,
  )
}

pub fn a_call_is_new_only_once_test() -> Nil {
  use database <- with_database
  let turn_id = turn()
  let start = fn(call_id, tool, arguments) {
    start(database, turn_id, call_id, tool, arguments, None)
  }
  let find = fn(call_id, arguments) {
    mcp_calls.find_call(
      database,
      turn_id:,
      call_id:,
      tool: "crm/find",
      arguments:,
      plan: None,
      route: None,
    )
  }
  assert find("c1", "{}") == Ok(New)
  assert start("c1", "crm/find", "{}") == Ok(New)
  assert start("c1", "crm/find", "{}") == Ok(Unfinished)
  assert find("c1", "{}") == Ok(Reused)
  assert start("c1", "crm/find", "{\"a\":1}") == Ok(Reused)
  assert start("c1", "crm/drop", "{}") == Ok(Reused)
  let finish = fn(call_id, result) {
    mcp_calls.finish_call(database, turn_id:, call_id:, result:)
  }
  assert finish("c1", "found") == Ok(Nil)
  let assert Error(mcp_calls.Broken(_)) = finish("c1", "other")
  let assert Error(mcp_calls.Broken(_)) = finish("c2", "found")
  assert start("c1", "crm/find", "{}") == Ok(Finished("found"))
  assert find("c1", "{}") == Ok(Reused)
  assert find("c1", "{\"a\":1}") == Ok(Reused)
  assert find("c2", "{}") == Ok(New)
}

pub fn recovery_needs_a_completed_receipt_for_the_exact_action_test() -> Nil {
  use db <- with_database
  let turn = turn()
  let check = fn(tool, args) {
    mcp_calls.completion(db, turn, "c1", tool, args)
  }
  assert check("crm/find", "{}") == Ok(None)
  assert start(db, turn, "c1", "crm/find", "{}", None) == Ok(New)
  assert check("crm/find", "{}") == Ok(Some(False))
  assert mcp_calls.finish_call(db, turn, "c1", "private") == Ok(Nil)
  assert check("crm/drop", "{}") == Ok(Some(False))
  assert check("crm/find", "{\"a\":1}") == Ok(Some(False))
  assert check("crm/find", "{}") == Ok(Some(True))
  assert mcp_calls.find_call(db, turn, "c1", "crm/find", "{}", None, None)
    == Ok(Reused)
}

pub fn a_call_is_let_through_once_test() -> Nil {
  use database <- with_database
  let turn_id = turn()
  let start = start(database, turn_id, _, "t", "{}", None)
  let allow = fn(call_id, tool) {
    mcp_calls.allow_call(
      database,
      turn_id:,
      call_id:,
      tool:,
      arguments: "{}",
      place: "https://server/mcp",
      plan: None,
    )
  }
  let close = mcp_calls.close_call(
    database,
    turn_id:,
    call_id: _,
    result: "not sent",
  )
  assert allow("c1", "t") == Ok(HeldBack)
  let assert Ok(New) = start("c1")
  assert allow("c1", "other") == Ok(HeldBack)
  assert allow("c1", "t") == Ok(LetThrough)
  assert allow("c1", "t") == Ok(HeldBack)
  // Whoever closes it learns that it may have been sent.
  assert close("c1") == Ok(NotClosed)
  let assert Ok(New) = start("c2")
  assert close("c2") == Ok(Closed)
  assert allow("c2", "t") == Ok(HeldBack)
  assert start("c2") == Ok(Finished("not sent"))
}

pub fn a_gateway_cannot_detach_a_call_from_its_plan_test() -> Nil {
  use database <- with_database
  let turn = turn()
  let place = "https://server/mcp"
  let assert Ok(New) =
    mcp_calls.start_call(
      database,
      turn,
      "p/1",
      "crm/find",
      "{}",
      turn,
      None,
      None,
      Some(place),
      Some("p"),
    )
  let allow = fn(plan) {
    mcp_calls.allow_call(database, turn, "p/1", "crm/find", "{}", place, plan)
  }
  assert allow(None) == Ok(HeldBack)
  assert allow(Some("other")) == Ok(HeldBack)
  assert allow(Some("p")) == Ok(LetThrough)
  assert mcp_calls.finish_call(database, turn, "p/1", "private") == Ok(Nil)
  assert mcp_calls.completion(database, turn, "p/1", "crm/find", "{}")
    == Ok(Some(True))
  assert mcp_calls.find_call(
      database,
      turn,
      "p/1",
      "crm/find",
      "{}",
      None,
      None,
    )
    == Ok(Reused)
}

pub fn of_twenty_at_once_one_is_new_test() -> Nil {
  use database <- with_database
  let turn_id = turn()
  let answers = process.new_subject()
  list.repeat(Nil, 20)
  |> list.each(fn(_) {
    use <- process.spawn
    start(database, turn_id, "c1", "crm/find", "{}", None)
    |> process.send(answers, _)
  })
  let seen =
    list.repeat(Nil, 20)
    |> list.map(fn(_) {
      let assert Ok(answer) = process.receive(answers, 10_000)
      answer
    })
  assert list.count(seen, fn(answer) { answer == Ok(New) }) == 1
  assert list.count(seen, fn(answer) { answer == Ok(Unfinished) }) == 19
}

pub fn a_turn_calls_a_tool_only_so_often_test() -> Nil {
  use database <- with_database
  let turn_id = turn()
  let start = fn(call_id, tool) {
    start(database, turn_id, call_id, tool, "{}", Some(2))
  }
  assert start("c1", "web/read") == Ok(New)
  assert start("c2", "web/read") == Ok(New)
  assert start("c3", "web/read") == Ok(TooMany)
  // Nothing was written, so nothing can be sent.
  assert mcp_calls.allow_call(
      database,
      turn_id:,
      call_id: "c3",
      tool: "web/read",
      place: "https://server/mcp",
      plan: None,
      arguments: "{}",
    )
    == Ok(HeldBack)
  // An engine that asks again hears what became of a call.
  assert start("c2", "web/read") == Ok(Unfinished)
  assert start("c4", "web/search") == Ok(New)
}

pub fn calls_at_once_keep_to_the_limit_test() -> Nil {
  use database <- with_database
  let turn_id = turn()
  let answers = process.new_subject()
  int.range(from: 1, to: 6, with: [], run: list.prepend)
  |> list.each(fn(number) {
    use <- process.spawn
    let assert Ok(answer) =
      storage.transaction(
        database,
        fn(_) { mcp_calls.TryAgain },
        fn(transaction) {
          let id = "c" <> int.to_string(number)
          let answer =
            start(transaction, turn_id, id, "web/read", "{}", Some(2))
          // The hub writes its action log before the end of the transaction.
          process.sleep(20)
          answer
        },
      )
    process.send(answers, answer)
  })
  let seen =
    list.repeat(Nil, 5)
    |> list.map(fn(_) {
      let assert Ok(answer) = process.receive(answers, 10_000)
      answer
    })
  assert list.count(seen, fn(answer) { answer == New }) == 2
}

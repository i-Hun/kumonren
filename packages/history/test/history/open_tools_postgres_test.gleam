//// Which tool each of many turns waits for, on a real PostgreSQL.

import gleam/dict
import gleam/int
import gleam/list
import gleam/option.{None}
import history.{ModelReply, Said, ToolCall, ToolResult, User}
import history/support

pub fn the_first_call_without_a_result_of_the_last_reply_test() -> Nil {
  use store, database <- support.with_store
  let #(waiting, done, quiet) = #(
    support.fresh_turn(),
    support.fresh_turn(),
    support.fresh_turn(),
  )
  let record = fn(turn_id, events) {
    list.index_map(events, fn(event, index) {
      let request_key = "event-" <> int.to_string(index + 1)
      let assert Ok(_) =
        history.record_event(store, turn_id:, request_key:, event:)
    })
  }
  let reply = fn(calls) { Said(ModelReply("", "", calls)) }
  let call = fn(id, name) { ToolCall(id, name, "{}") }
  let result = fn(id) { Said(ToolResult(id, "ok", None)) }
  record(waiting, [
    reply([call("a", "old")]),
    result("a"),
    reply([call("b", "read"), call("c", "bash"), call("d", "send")]),
    result("b"),
  ])
  record(done, [reply([call("a", "read")]), result("a")])
  record(quiet, [Said(User("Hello"))])
  assert history.open_tools(database, [waiting, done, quiet, "none"])
    == Ok(dict.from_list([#(waiting, "bash")]))
}

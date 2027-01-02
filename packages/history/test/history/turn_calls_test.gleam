//// What a list of steps reads of the calls of a turn, on a real PostgreSQL.

import gleam/dict
import gleam/int
import gleam/list
import gleam/option.{None}
import gleam/string
import history.{type Event, CallHeld, CallStarted, Said}
import history/support
import history/turn_calls/postgres.{Cut}
import turn_calls.{Call, Held, Returned, Started, Unmarked}

fn record(
  store: history.HistoryStore,
  turn_id: String,
  events: List(Event),
) -> Nil {
  list.index_map(events, fn(event, index) {
    let request_key = int.to_string(index)
    let assert Ok(_) =
      history.record_event(store, turn_id:, request_key:, event:)
  })
  Nil
}

fn reply(calls: List(#(String, String, String))) -> Event {
  let calls =
    list.map(calls, fn(call) { history.ToolCall(call.0, call.1, call.2) })
  Said(history.ModelReply("", "", calls))
}

fn result(id: String, text: String) -> Event {
  Said(history.ToolResult(id, text, None))
}

pub fn each_call_has_what_became_of_it_before_the_next_reply_test() -> Nil {
  use store, database <- support.with_store
  let turn = support.fresh_turn()
  record(store, turn, [
    Said(history.User("question")),
    // The provider gives the id c1 again in each of its replies.
    reply([#("c1", "read", "{}"), #("c2", "read", "{}")]),
    CallStarted("c1"),
    result("c1", "one"),
    CallStarted("c2"),
    result("c2", "two"),
    reply([]),
    reply([#("c1", "a", "{}"), #("c2", "b", "{}"), #("c3", "c", "{}")]),
    CallStarted("c1"),
    CallHeld("c1"),
    CallStarted("c2"),
  ])
  assert turn_calls.list(database, turn)
    == Ok([
      Call(1, 2, 1, Returned, 4),
      Call(1, 2, 2, Returned, 6),
      Call(3, 8, 1, Held, 10),
      Call(3, 8, 2, Started, 11),
      Call(3, 8, 3, Unmarked, 8),
    ])
  assert turn_calls.list(database, support.fresh_turn()) == Ok([])
}

pub fn texts_are_cut_and_keep_their_length_test() -> Nil {
  use store, database <- support.with_store
  let turn = support.fresh_turn()
  let long = string.repeat("Ж", 30)
  // A null character, and the text that only spells its escape.
  let odd = "a\u{0}\u{0}b \\u0000 \\\\u0000"
  record(store, turn, [
    reply([#("c1", "read", long), #("c2", "other", odd)]),
    result("c1", odd),
    result("c2", long),
  ])
  let shown = "a\u{FFFD}\u{FFFD}b \\u0000 \\\\u0000"
  let short = Cut(string.repeat("Ж", 20), 30)
  assert turn_calls.requests(database, turn, [1], 20)
    == Ok(
      dict.from_list([
        #(#(1, 1), #("read", short)),
        #(#(1, 2), #("other", Cut(shown, 19))),
      ]),
    )
  assert turn_calls.results(database, turn, [2, 3], 20)
    == Ok(dict.from_list([#(2, Cut(shown, 19)), #(3, short)]))
  assert turn_calls.results(database, turn, [1], 20) == Ok(dict.new())
}

pub fn many_turns_are_counted_in_one_look_test() -> Nil {
  use store, database <- support.with_store
  let #(one, other) = #(support.fresh_turn(), support.fresh_turn())
  let offer = #("c1", "skills", "{\"a\":\"\\u0000\"}")
  record(store, one, [
    reply([offer, #("c2", "skills", "refused"), #("c3", "read", "skills")]),
    result("c1", "yes"),
    result("c2", "no"),
    result("c3", "yes"),
    // The same id, and another result: only the call before was answered so.
    reply([#("c1", "skills", "later")]),
    result("c1", "no"),
  ])
  record(store, other, [Said(history.User("nothing")), reply([])])
  let asked = [one, other, support.fresh_turn()]
  assert turn_calls.count(database, asked)
    == Ok(dict.from_list([#(one, 4), #(other, 0)]))
  assert turn_calls.answered_with(database, asked, "skills", "yes")
    == Ok(dict.from_list([#(one, [offer.2])]))
}

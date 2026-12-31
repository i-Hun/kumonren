//// Random histories for the property tests, and PostgreSQL test setup.

import envoy
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{None}
import gleam/string
import history
import history/domain.{
  type Event, type Recorded, Compacted, ModelReply, Recorded, ResultRemoved,
  ResultRetold, ResultShortened, Said, Summarized, ToolCall, ToolResult, User,
}
import pog
import qcheck.{type Generator}
import storage

pub fn with_store(run: fn(history.HistoryStore, pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) = storage.pool(process.new_name("test_pool"), url, 10)
  let assert Ok(started) = pog.start(config)
  run(history.postgres(started.data), started.data)
  // Without this every test keeps its connections until the module ends.
  process.send_exit(started.pid)
}

pub fn fresh_turn() -> String {
  "turn-" <> int.to_string(int.random(1_000_000_000))
}

pub fn numbered(events: List(Event)) -> List(Recorded) {
  list.index_map(events, fn(event, index) { Recorded(index + 1, event) })
}

pub fn reply(ids: List(String)) -> Event {
  Said(ModelReply(
    "reply",
    "",
    list.map(ids, fn(id) { ToolCall(id, "atlas.read", "{}") }),
  ))
}

/// What `decide` says about the event as the next one of the history.
pub fn decision(events: List(Recorded), event: Event) -> domain.Decision {
  let assert Ok(entry) = domain.entry("turn", "key", event)
  domain.decide(entry, None, events)
}

/// Adds the event if the rules of the history allow it.
pub fn add(events: List(Recorded), event: Event) -> List(Recorded) {
  case decision(events, event) {
    domain.Write ->
      list.append(events, [Recorded(list.length(events) + 1, event)])
    domain.Replay(_) | domain.Refuse(_) -> events
  }
}

/// A random history: any events in any order, of which only the allowed ones
/// stay. It often ends with open calls, as after a crash.
pub fn histories() -> Generator(List(Recorded)) {
  use steps <- qcheck.map(qcheck.generic_list(step(), qcheck.bounded_int(0, 40)))
  list.fold([Said(User("task")), ..steps], [], add)
}

pub fn text() -> Generator(String) {
  use #(count, letter) <- qcheck.map(qcheck.tuple2(
    qcheck.bounded_int(1, 400),
    qcheck.from_generators(qcheck.return("a"), [
      qcheck.return("Ж"),
      qcheck.return("😀"),
    ]),
  ))
  string.repeat(letter, count)
}

/// Few ids, so that later replies use an id again.
fn step() -> Generator(Event) {
  let id =
    qcheck.map(qcheck.bounded_int(1, 3), fn(n) { "c" <> int.to_string(n) })
  let number = qcheck.bounded_int(1, 40)
  let result =
    qcheck.map2(id, text(), fn(id, text) { Said(ToolResult(id, text, None)) })
  qcheck.from_generators(result, [
    result,
    result,
    qcheck.map(text(), fn(text) { Said(User(text)) }),
    qcheck.map(qcheck.generic_list(id, qcheck.bounded_int(0, 3)), fn(ids) {
      reply(list.unique(ids))
    }),
    qcheck.map(number, fn(n) { Compacted(Summarized(n, "summary")) }),
    qcheck.map(number, fn(n) { Compacted(ResultRemoved(n)) }),
    qcheck.map(number, fn(n) { Compacted(ResultShortened(n, n)) }),
    qcheck.map(number, fn(n) { Compacted(ResultRetold(n, "retold")) }),
  ])
}

//// Behaviour of the slice with a fake store. No database needed.

import gleam/list
import gleam/option.{None}
import gleam/string
import history/codec
import history/domain.{Compacted, ModelReply, Said, Summarized, ToolCall, User}
import history/ports
import history/record_event/handler.{Command}
import history/support

const hello =
  Command(turn_id: "turn", request_key: "key", event: Said(User("Hello")))

fn answering(receipt: ports.Receipt) -> ports.HistoryStore {
  ports.HistoryStore(..support.holding([]), record: fn(entry) {
    assert domain.turn_id(entry) == "turn"
    assert domain.request_key(entry) == "key"
    assert domain.event(entry) == Said(User("Hello"))
    Ok(receipt)
  })
}

pub fn an_event_is_added_or_was_there_test() -> Nil {
  assert handler.handle(answering(ports.Added(1)), hello) == Ok(ports.Added(1))
  assert handler.handle(answering(ports.AlreadyThere(1)), hello)
    == Ok(ports.AlreadyThere(1))
}

pub fn an_invalid_event_never_reaches_the_store_test() -> Nil {
  let store = support.holding([])
  assert handler.handle(store, Command(..hello, turn_id: ""))
    == Error(handler.Rejected(domain.InvalidTurnId))
  assert handler.handle(
      store,
      Command(..hello, event: Compacted(Summarized(1, ""))),
    )
    == Error(handler.Rejected(domain.EmptySummary))
}

pub fn store_errors_stay_typed_test() -> Nil {
  let handle = fn(error) { handler.handle(support.failing(error), hello) }
  assert handle(ports.StoreUnavailable) == Error(handler.TryAgain)
  assert handle(ports.StoreDefect("x")) == Error(handler.Failed("x"))
  assert handle(ports.StoreRefused(domain.CallsOpen))
    == Error(handler.Refused(domain.CallsOpen))
}

pub fn every_event_of_a_list_has_a_key_of_its_own_test() -> Nil {
  let append = fn(entries) {
    assert list.map(entries, domain.request_key) == ["key-1", "key-2"]
    Ok([ports.Added(1), ports.Added(2)])
  }
  let events = [Said(User("one")), Said(User("two"))]
  assert handler.handle_all(append, "turn", "key", events, None)
    == Ok([ports.Added(1), ports.Added(2)])
}

pub fn one_invalid_event_refuses_the_list_test() -> Nil {
  let append = fn(_) { panic as "the store must not be written" }
  let events = [Said(User("one")), Compacted(Summarized(1, ""))]
  assert handler.handle_all(append, "turn", "key", events, None)
    == Error(handler.Rejected(domain.EmptySummary))
}

/// A repeat brings the same list. One that is known in part is another list.
pub fn a_list_known_in_part_is_refused_test() -> Nil {
  let append = fn(_) { Ok([ports.AlreadyThere(1), ports.Added(9)]) }
  let events = [Said(User("one")), Said(User("two"))]
  assert handler.handle_all(append, "turn", "key", events, None)
    == Error(handler.Refused(domain.RequestKeyReused))
}

pub fn a_stored_reply_keeps_its_reasoning_test() -> Nil {
  let reply = fn(reasoning) {
    Said(ModelReply("said", reasoning, [ToolCall("a", "read", "{}")]))
  }
  let #(kind, body) = codec.encode(reply("I \"must\" read"), None)
  assert codec.decode(kind, body) == Ok(reply("I \"must\" read"))
}

pub fn a_reply_stored_without_reasoning_is_still_read_test() -> Nil {
  let body = "{\"text\":\"said\",\"tool_calls\":[]}"
  assert codec.decode("model_reply", body)
    == Ok(Said(ModelReply("said", "", [])))
  let assert Error(codec.UnreadableBody(_)) =
    codec.stored("model_reply", body, codec.Replaying)
  Nil
}

pub fn the_reasoning_counts_in_the_size_of_an_event_test() -> Nil {
  let half = string.repeat("a", domain.event_byte_limit / 2)
  let entry = fn(reasoning) {
    domain.entry("turn", "key", Said(ModelReply(half, reasoning, [])))
  }
  let assert Ok(_) = entry(half)
  assert entry(half <> "a")
    == Error(domain.EventTooLarge(domain.event_byte_limit))
}

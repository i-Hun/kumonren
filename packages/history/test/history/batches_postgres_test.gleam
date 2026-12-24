import gleam/int
import gleam/option.{type Option, None, Some}
import history.{
  Batch, CallHeld, CallStarted, Compacted, ModelReply, Recorded, ResultRemoved,
  Said, System, ToolCall, ToolResult, User,
}
import history/codec
import history/domain
import history/record_event/sql
import history/support
import pog
import storage

fn append(
  db: pog.Connection,
  turn_id: String,
  request_key: String,
  events: List(history.Event),
  replay: Option(String),
) -> Result(history.WriteResult, history.Refusal) {
  storage.transaction(db, on_failure: fn(_) { history.TryAgain }, run: fn(tx) {
    history.record_batch(tx, turn_id:, request_key:, events:, replay:)
  })
}

pub fn the_opening_is_the_replay_input_of_the_first_batch_test() -> Nil {
  use store, db <- support.with_store
  let turn_id = support.fresh_turn()
  assert history.opening(db, turn_id:) == Ok(None)
  let events = [Said(System("rules")), Said(User("task"))]
  assert append(db, turn_id, "open", events, Some("opening"))
    == Ok(history.Written)
  assert append(db, turn_id, "more", [Said(User("more"))], Some("later"))
    == Ok(history.Written)
  assert history.opening(db, turn_id:) == Ok(Some("opening"))

  // A batch without replay input, and an event from before there were batches.
  let without = support.fresh_turn()
  assert append(db, without, "open", events, None) == Ok(history.Written)
  assert history.opening(db, turn_id: without) == Ok(None)
  let old = support.fresh_turn()
  assert history.record_event(store, old, "open", Said(User("task")))
    == Ok(history.Added(1))
  assert history.opening(db, turn_id: old) == Ok(None)
  assert history.opening(db, turn_id: "") == Error(history.InvalidTurnId)
}

pub fn a_batch_round_trips_without_changing_the_normal_history_test() -> Nil {
  use store, db <- support.with_store
  let turn_id = support.fresh_turn()
  let system = Said(System("rules"))
  let user = Said(User("task"))
  let reply = Said(ModelReply("done", "reasoning", []))
  let metadata = "opaque \"text\"\n\u{0000}"
  assert append(db, turn_id, "open-1", [system, user], Some(metadata))
    == Ok(history.Written)
  assert append(db, turn_id, "finish", [reply], Some("stop"))
    == Ok(history.Written)
  assert history.read_batches(db, turn_id:)
    == Ok([Batch(metadata, [system, user]), Batch("stop", [reply])])
  assert history.read_history(store, turn_id:)
    == Ok([Recorded(1, system), Recorded(2, user), Recorded(3, reply)])
}

pub fn a_call_and_its_result_keep_separate_boundaries_test() -> Nil {
  use _, db <- support.with_store
  let turn_id = support.fresh_turn()
  let call = Said(ModelReply("", "", [ToolCall("a", "read", "{}")]))
  let started = [CallStarted("a")]
  let result = [Said(ToolResult("a", "ok", None))]
  assert append(db, turn_id, "call", [call], Some("reply"))
    == Ok(history.Written)
  assert append(db, turn_id, "start", started, Some("tool"))
    == Ok(history.Written)
  assert append(db, turn_id, "end", result, Some("tool")) == Ok(history.Written)
  assert history.read_batches(db, turn_id:)
    == Ok([
      Batch("reply", [call]),
      Batch("tool", started),
      Batch("tool", result),
    ])
}

pub fn a_repeat_must_match_the_replay_and_the_whole_batch_test() -> Nil {
  use _, db <- support.with_store
  let turn_id = support.fresh_turn()
  let events = [Said(System("rules")), Said(User("task"))]
  let record = fn(events, replay) { append(db, turn_id, "k", events, replay) }
  assert record(events, Some("one")) == Ok(history.Written)
  assert record(events, Some("one")) == Ok(history.Replayed)
  assert record(events, Some("two")) == Error(history.RequestKeyReused)
  assert record(events, None) == Error(history.RequestKeyReused)
  assert record([Said(System("rules"))], Some("one"))
    == Error(history.RequestKeyReused)
  assert history.read_batches(db, turn_id:) == Ok([Batch("one", events)])
}

pub fn missing_or_legacy_events_cannot_supply_a_replay_test() -> Nil {
  use store, db <- support.with_store
  let turn_id = support.fresh_turn()
  let events = [Said(User("task"))]
  let assert Error(history.Failed(_)) = history.read_batches(db, turn_id:)
  assert history.read_batches(db, turn_id: "") == Error(history.InvalidTurnId)
  assert append(db, turn_id, "empty", [], Some("one"))
    == Error(history.InvalidNumber)
  assert append(db, turn_id, "open", events, None) == Ok(history.Written)
  assert append(db, turn_id, "open", events, Some("new"))
    == Error(history.RequestKeyReused)
  let assert Error(history.Failed(_)) = history.read_batches(db, turn_id:)
  let reply = Said(ModelReply("done", "", []))
  assert append(db, turn_id, "reply", [reply], Some("stop"))
    == Ok(history.Written)
  let assert Error(history.Failed(_)) = history.read_batches(db, turn_id:)
  assert history.read_history(store, turn_id:)
    == Ok([Recorded(1, Said(User("task"))), Recorded(2, reply)])
}

pub fn unsupported_events_are_not_silently_dropped_test() -> Nil {
  use _, db <- support.with_store
  let call = Said(ModelReply("", "", [ToolCall("a", "read", "{}")]))
  let check = fn(events) {
    let turn_id = support.fresh_turn()
    assert append(db, turn_id, "k", events, Some("one")) == Ok(history.Written)
    let assert Error(history.Failed(_)) = history.read_batches(db, turn_id:)
    Nil
  }
  check([call, CallStarted("a"), CallHeld("a")])
  check([call, Said(ToolResult("a", "ok", None)), Compacted(ResultRemoved(2))])
}

pub fn a_missing_or_mismatched_member_invalidates_the_whole_batch_test() -> Nil {
  use _, db <- support.with_store
  let check = fn(sequence, member) {
    let turn_id = support.fresh_turn()
    let assert Ok(_) = sql.lock_turn(db, turn_id)
    let insert = fn(sequence, member) {
      let #(kind, body) = codec.encode(domain.Said(domain.User("task")), member)
      let key = "k-" <> int.to_string(sequence)
      let assert Ok(_) =
        sql.insert_event(db, turn_id, sequence, key, kind, body)
      Nil
    }
    insert(1, Some(domain.Member("k", 1, 2, Some("one"))))
    case sequence {
      1 -> Nil
      _ -> insert(sequence, member)
    }
    let assert Ok(_) = sql.advance_turn(db, turn_id, sequence)
    let assert Error(history.Failed(_)) = history.read_batches(db, turn_id:)
    Nil
  }
  check(1, None)
  check(3, Some(domain.Member("k", 2, 2, None)))
  check(2, Some(domain.Member("other", 2, 2, None)))
  check(2, Some(domain.Member("k", 1, 2, None)))
  check(2, Some(domain.Member("k", 2, 2, Some("two"))))
  check(2, Some(domain.Member("k", 2, 3, None)))
  check(2, None)
}

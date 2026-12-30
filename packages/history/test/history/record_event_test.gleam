import gleam/option.{None}
import gleam/string
import history
import history/codec
import history/domain.{ModelReply, Said, ToolCall}
import history/support
import storage

pub fn invalid_events_are_refused_without_writing_test() -> Nil {
  use store, database <- support.with_store
  let turn_id = support.fresh_turn()
  let valid = history.Said(history.User("one"))
  let invalid = history.Compacted(history.Summarized(1, ""))
  assert history.record_event(
      store,
      turn_id: "",
      request_key: "k",
      event: valid,
    )
    == Error(history.InvalidTurnId)
  assert history.record_event(store, turn_id:, request_key: "k", event: invalid)
    == Error(history.EmptySummary)
  let assert Ok(Nil) =
    storage.transaction(
      database,
      on_failure: fn(_) { history.TryAgain },
      run: fn(transaction) {
        assert history.record_batch(
            transaction,
            turn_id:,
            request_key: "k",
            events: [valid, invalid],
            replay: None,
          )
          == Error(history.EmptySummary)
        assert history.read_history(history.postgres(transaction), turn_id:)
          == Ok([])
        Ok(Nil)
      },
    )
  Nil
}

pub fn legacy_batch_members_keep_their_numbered_request_keys_test() -> Nil {
  use store, database <- support.with_store
  let turn_id = support.fresh_turn()
  let first = history.Said(history.User("one"))
  let second = history.Said(history.User("two"))
  assert storage.transaction(
      database,
      on_failure: fn(_) { history.TryAgain },
      run: fn(transaction) {
        history.record_batch(
          transaction,
          turn_id:,
          request_key: "k",
          events: [first, second],
          replay: None,
        )
      },
    )
    == Ok(history.Written)
  assert history.record_event(store, turn_id:, request_key: "k-1", event: first)
    == Ok(history.AlreadyThere(1))
  assert history.record_event(
      store,
      turn_id:,
      request_key: "k-2",
      event: second,
    )
    == Ok(history.AlreadyThere(2))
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

import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import history.{
  Batch, CallHeld, CallStarted, Compacted, ModelReply, Recorded, ResultRemoved,
  ResultRetold, Said, Summarized, System, ToolCall, ToolResult, User,
}
import history/codec
import history/domain
import history/record_event/sql
import history/support
import pog
import storage

fn append(
  database: pog.Connection,
  turn_id: String,
  request_key: String,
  events: List(history.Event),
  replay: Option(String),
) -> Result(history.WriteResult, history.Refusal) {
  storage.transaction(
    database,
    on_failure: fn(_) { history.TryAgain },
    run: fn(transaction) {
      history.record_batch(
        transaction,
        turn_id:,
        request_key:,
        events:,
        replay:,
      )
    },
  )
}

pub fn the_opening_is_the_replay_input_of_the_first_batch_test() -> Nil {
  use store, database <- support.with_store
  let turn_id = support.fresh_turn()
  assert history.opening(database, turn_id:) == Ok(None)
  let events = [Said(System("rules")), Said(User("task"))]
  assert append(database, turn_id, "open", events, Some("opening"))
    == Ok(history.Written)
  assert append(database, turn_id, "more", [Said(User("more"))], Some("later"))
    == Ok(history.Written)
  assert history.opening(database, turn_id:) == Ok(Some("opening"))

  // A batch without replay input, and an event from before there were batches.
  let without = support.fresh_turn()
  assert append(database, without, "open", events, None) == Ok(history.Written)
  assert history.opening(database, turn_id: without) == Ok(None)
  let old = support.fresh_turn()
  assert history.record_event(store, old, "open", Said(User("task")))
    == Ok(history.Added(1))
  assert history.opening(database, turn_id: old) == Ok(None)
  assert history.opening(database, turn_id: "") == Error(history.InvalidTurnId)
}

pub fn a_batch_round_trips_without_changing_the_normal_history_test() -> Nil {
  use store, database <- support.with_store
  let turn_id = support.fresh_turn()
  let system = Said(System("rules"))
  let user = Said(User("task"))
  let reply = Said(ModelReply("done", "reasoning", []))
  let metadata = "opaque \"text\"\n\u{0000}"
  assert append(database, turn_id, "open-1", [system, user], Some(metadata))
    == Ok(history.Written)
  assert append(database, turn_id, "finish", [reply], Some("stop"))
    == Ok(history.Written)
  assert history.read_batches(database, turn_id:)
    == Ok([Batch(metadata, [system, user]), Batch("stop", [reply])])
  assert history.read_history(store, turn_id:)
    == Ok([Recorded(1, system), Recorded(2, user), Recorded(3, reply)])
  assert history.read_reported(database, turn_id, None)
    == Ok([
      #(Recorded(1, system), Some(metadata)),
      #(Recorded(2, user), Some(metadata)),
      #(Recorded(3, reply), Some("stop")),
    ])
}

pub fn transaction_reads_see_uncommitted_batch_events_test() -> Nil {
  use store, database <- support.with_store
  let turn_id = support.fresh_turn()
  let call = ToolCall("a", "read", "{}")
  let reply = Said(ModelReply("", "", [call]))
  let started = CallStarted("a")
  assert storage.transaction(
      database,
      on_failure: fn(_) { history.TryAgain },
      run: fn(transaction) {
        assert history.record_batch(
            transaction,
            turn_id:,
            request_key: "k",
            events: [reply, started],
            replay: Some("replay"),
          )
          == Ok(history.Written)
        assert history.has_batch(transaction, turn_id, "k") == Ok(True)
        assert history.read_history(history.postgres(transaction), turn_id:)
          == Ok([Recorded(1, reply), Recorded(2, started)])
        assert history.read_reported(transaction, turn_id, None)
          == Ok([
            #(Recorded(1, reply), Some("replay")),
            #(Recorded(2, started), Some("replay")),
          ])
        let assert Ok([#(running, _)]) =
          history.started_tools(transaction, turn_id)
        assert running == call
        Error(history.CallsOpen)
      },
    )
    == Error(history.CallsOpen)
  assert history.read_history(store, turn_id:) == Ok([])
}

pub fn a_call_and_its_result_keep_separate_boundaries_test() -> Nil {
  use _, database <- support.with_store
  let turn_id = support.fresh_turn()
  let call = Said(ModelReply("", "", [ToolCall("a", "read", "{}")]))
  let started = [CallStarted("a")]
  let result = [Said(ToolResult("a", "ok", None))]
  assert append(database, turn_id, "call", [call], Some("reply"))
    == Ok(history.Written)
  assert append(database, turn_id, "start", started, Some("tool"))
    == Ok(history.Written)
  assert append(database, turn_id, "end", result, Some("tool"))
    == Ok(history.Written)
  assert history.read_batches(database, turn_id:)
    == Ok([
      Batch("reply", [call]),
      Batch("tool", started),
      Batch("tool", result),
    ])
}

pub fn only_running_calls_of_the_last_reply_count_as_started_test() -> Nil {
  use _, database <- support.with_store
  let turn_id = support.fresh_turn()
  let running = fn() { history.started_tools(database, turn_id) }
  assert running() == Ok([])
  let queued = ToolCall("a", "read", "{}")
  let waiting = ToolCall("b", "process", "{\"action\":\"wait\",\"id\":1}")
  let done = ToolCall("c", "read", "{}")
  let held = ToolCall("d", "write", "{}")
  let events = [
    Said(ModelReply("", "", [queued])),
    CallStarted("a"),
    Said(ToolResult("a", "old", None)),
    Said(ModelReply("", "", [queued, waiting, done, held])),
    CallStarted("d"),
    CallStarted("c"),
    CallStarted("b"),
    CallHeld("d"),
    Said(ToolResult("c", "result\u{0000}", None)),
  ]
  assert append(database, turn_id, "calls", events, None) == Ok(history.Written)
  let assert Ok([#(running_call, since)]) = running()
  assert running_call == waiting
  assert append(database, turn_id, "resume", [CallStarted("d")], None)
    == Ok(history.Written)
  let assert Ok([first, #(resumed, later)]) = running()
  assert first == #(waiting, since)
  assert resumed == held
  assert later > since
  let result = [Said(ToolResult("b", "finished", None))]
  assert append(database, turn_id, "finish", result, None)
    == Ok(history.Written)
  assert running() == Ok([#(held, later)])
  assert history.started_tools(database, "") == Error(history.InvalidTurnId)
}

pub fn a_repeat_must_match_the_replay_and_the_whole_batch_test() -> Nil {
  use _, database <- support.with_store
  let turn_id = support.fresh_turn()
  let events = [Said(System("rules")), Said(User("task"))]
  let record = fn(events, replay) {
    append(database, turn_id, "k", events, replay)
  }
  assert record(events, Some("one")) == Ok(history.Written)
  assert record(events, Some("one")) == Ok(history.Replayed)
  assert record(events, Some("two")) == Error(history.RequestKeyReused)
  assert record(events, None) == Error(history.RequestKeyReused)
  assert record([Said(System("rules"))], Some("one"))
    == Error(history.RequestKeyReused)
  assert history.read_batches(database, turn_id:) == Ok([Batch("one", events)])
}

pub fn missing_or_legacy_events_cannot_supply_a_replay_test() -> Nil {
  use store, database <- support.with_store
  let turn_id = support.fresh_turn()
  let events = [Said(User("task"))]
  let assert Error(history.Failed(_)) = history.read_batches(database, turn_id:)
  assert history.read_batches(database, turn_id: "")
    == Error(history.InvalidTurnId)
  assert append(database, turn_id, "empty", [], Some("one"))
    == Error(history.InvalidNumber)
  assert append(database, turn_id, "open", events, None) == Ok(history.Written)
  assert append(database, turn_id, "open", events, Some("new"))
    == Error(history.RequestKeyReused)
  let assert Error(history.Failed(_)) = history.read_batches(database, turn_id:)
  let reply = Said(ModelReply("done", "", []))
  assert append(database, turn_id, "reply", [reply], Some("stop"))
    == Ok(history.Written)
  let assert Error(history.Failed(_)) = history.read_batches(database, turn_id:)
  assert history.read_history(store, turn_id:)
    == Ok([Recorded(1, Said(User("task"))), Recorded(2, reply)])
}

pub fn unsupported_events_are_not_silently_dropped_test() -> Nil {
  use _, database <- support.with_store
  let call = Said(ModelReply("", "", [ToolCall("a", "read", "{}")]))
  let check = fn(events) {
    let turn_id = support.fresh_turn()
    assert append(database, turn_id, "k", events, Some("one"))
      == Ok(history.Written)
    let assert Error(history.Failed(_)) =
      history.read_batches(database, turn_id:)
    Nil
  }
  check([call, CallStarted("a"), CallHeld("a")])
  check([call, Said(ToolResult("a", "ok", None)), Compacted(ResultRemoved(2))])
}

pub fn a_missing_or_mismatched_member_invalidates_the_whole_batch_test() -> Nil {
  use _, database <- support.with_store
  let check = fn(sequence, member) {
    let turn_id = support.fresh_turn()
    let assert Ok(_) = sql.lock_turn(database, turn_id)
    let insert = fn(sequence, member) {
      let #(kind, body) = codec.encode(domain.Said(domain.User("task")), member)
      let key = "k-" <> int.to_string(sequence)
      let assert Ok(_) =
        sql.insert_event(database, turn_id, sequence, key, kind, body)
      Nil
    }
    insert(1, Some(domain.Member("k", 1, 2, Some("one"))))
    case sequence {
      1 -> Nil
      _ -> insert(sequence, member)
    }
    let assert Error(history.Failed(_)) =
      history.read_batches(database, turn_id:)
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

/// A long journal stays in the database, apart from its newest part.
pub fn the_newest_part_is_the_last_summary_and_the_last_replies_test() -> Nil {
  use _, database <- support.with_store
  let turn_id = support.fresh_turn()
  let add = fn(key, events, replay) {
    assert append(database, turn_id, key, events, replay) == Ok(history.Written)
  }
  let step = fn(id, output) {
    let reply = Said(ModelReply("", "", [ToolCall(id, "read", "{}")]))
    add(id, [reply, CallStarted(id)], None)
    add(id <> "-result", [Said(ToolResult(id, output, None))], Some(id))
  }
  let summary = fn(through, text) {
    let event = Compacted(Summarized(through:, summary: text))
    add("summary-" <> text, [event], None)
    event
  }
  // A retelling is a checkpoint too, and may speak of summaries.
  let retold = "{\"change\":\"summarized\"}"
  let long = string.repeat("a", 5000) <> string.repeat("z", 5000)
  add("open", [Said(System("rules")), Said(User("task"))], None)
  step("a", "one")
  step("b", "two")
  let _ = summary(5, "old")
  step("c", long)
  let newest = summary(8, "new")
  step("d", "three")
  add("retold", [Compacted(ResultRetold(12, retold))], None)
  step("e", "null \u{0000}" <> long)

  let assert Ok(rows) = history.read_reported(database, turn_id, Some(2))
  let assert [
    #(Recorded(13, summary), None),
    #(Recorded(14, Said(ModelReply(..))), None),
    #(Recorded(15, CallStarted("d")), None),
    #(Recorded(16, Said(ToolResult("d", "three", None))), Some("d")),
    #(Recorded(18, Said(ModelReply(..))), None),
    #(Recorded(19, CallStarted("e")), None),
    #(Recorded(20, Said(ToolResult("e", whole, None))), Some("e")),
  ] = rows
  assert summary == newest
  assert string.length(whole) == 10_006
  let assert Ok(rows) = history.read_reported(database, turn_id, Some(3))
  let assert Ok(#(Recorded(_, Said(ToolResult("c", cut, None))), _)) =
    list.find(rows, fn(row) { { row.0 }.sequence == 12 })
  assert cut == string.repeat("a", 2000) <> string.repeat("z", 2000)
  assert history.read_reported(database, support.fresh_turn(), Some(2))
    == Ok([])
}

import gleam/dict
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{None}
import gleam/result
import history
import history/record_event/sql
import history/support
import pog
import storage

pub fn each_turn_read_refuses_an_invalid_id_test() -> Nil {
  use store, database <- support.with_store
  assert history.read_history(store, turn_id: "a b")
    == Error(history.InvalidTurnId)
  assert history.read_reported(database, "a b", None)
    == Error(history.InvalidTurnId)
}

pub fn an_unreadable_row_is_a_defect_not_empty_history_test() -> Nil {
  use store, database <- support.with_store
  let turn_id = support.fresh_turn()
  let assert Ok(_) = sql.lock_turn(database, turn_id)
  let assert Ok(_) =
    sql.insert_event(database, turn_id, 1, "bad", "tool_result", "{}")
  let failure = history.Failed("event 1 cannot be read as tool_result")
  assert history.read_history(store, turn_id:) == Error(failure)
  assert history.read_result(store, turn_id:, result: 1, offset: 0, bytes: 4)
    == Error(failure)
  assert prepare(store, turn_id) == Error(failure)
  assert history.record_event(
      store,
      turn_id:,
      request_key: "bad",
      event: history.Said(history.User("new")),
    )
    == Error(history.Failed("cannot read stored event"))
}

pub fn postgres_unavailability_stays_retriable_test() -> Nil {
  let name = process.new_name("history_offline_test")
  let assert Ok(config) =
    storage.fail_fast_pool(name, "postgres://nobody@127.0.0.1:1/none", 1)
  let assert Ok(pool) = pog.start(config)
  let store = history.postgres(pool.data)
  let turn_id = "turn"
  let jobs = [
    fn() { history.read_history(store, turn_id:) |> result.replace(Nil) },
    fn() { prepare(store, turn_id) |> result.replace(Nil) },
    fn() {
      history.read_result(store, turn_id:, result: 1, offset: 0, bytes: 4)
      |> result.replace(Nil)
    },
    fn() {
      history.record_event(
        store,
        turn_id:,
        request_key: "new",
        event: history.Said(history.User("new")),
      )
      |> result.replace(Nil)
    },
    fn() {
      history.add_text_part(pool.data, turn_id:, text: "part")
      |> result.replace(Nil)
    },
    fn() {
      history.text_parts(store, turn_id:, from: 1, to: 1) |> result.replace(Nil)
    },
  ]
  let inbox = process.new_subject()
  list.each(jobs, fn(job) { process.spawn(fn() { process.send(inbox, job()) }) })
  list.each(jobs, fn(_) {
    assert process.receive(inbox, within: 3000) == Ok(Error(history.TryAgain))
  })
  process.send_exit(pool.pid)
}

/// Openings are long and no step, so a list of steps leaves them out.
pub fn many_turns_give_their_steps_test() -> Nil {
  use store, _ <- support.with_store
  let #(one, other) = #(support.fresh_turn(), support.fresh_turn())
  let call = history.ToolCall("c1", "read_file", "{}")
  let reply = history.Said(history.ModelReply("", "", [call]))
  let record = fn(turn, events) {
    use event, number <- list.index_map(events)
    let request_key = int.to_string(number)
    let assert Ok(_) =
      history.record_event(store, turn_id: turn, request_key:, event:)
  }
  let _ = record(one, [history.Said(history.User("question")), reply])
  let _ = record(other, [history.Said(history.User("nothing came of it"))])
  assert history.steps(store, [one, other, support.fresh_turn()])
    == Ok(dict.from_list([#(one, [reply])]))
}

fn prepare(
  store: history.HistoryStore,
  turn_id: String,
) -> Result(history.Context, history.Refusal) {
  history.prepare_context(
    store,
    turn_id:,
    summary: None,
    said: [],
    exchanges: [],
    input_tokens: 1000,
    full_tokens: 1000,
    result_bytes: 1000,
    image_tokens: 0,
    density: None,
    summary_input: None,
    force: False,
    compact: None,
  )
}

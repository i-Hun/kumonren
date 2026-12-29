//// The action log on a real PostgreSQL, under the rules of `audit_postgres_test`.

import audit
import audit/sql
import envoy
import gleam/dict
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import pog
import storage

fn with_db(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) = storage.pool(process.new_name("action_pool"), url, 1)
  let assert Ok(started) = pog.start(config)
  run(started.data)
  process.send_exit(started.pid)
}

fn fresh(prefix: String) -> String {
  prefix <> "/" <> int.to_string(int.random(1_000_000_000))
}

fn action(target: String) -> audit.Action {
  audit.Action(
    actor: audit.Person("p1"),
    on_behalf_of: Some("p2"),
    name: "thing.done",
    target:,
    outcome: audit.Done,
    facts: dict.from_list([
      #("turn_id", audit.Code("t-1")),
      #("count", audit.Number(3)),
    ]),
  )
}

fn stored(database: pog.Connection, target: String) -> List(audit.Action) {
  everything(database, 0)
  |> list.filter(fn(record) { record.action.target == target })
  |> list.map(fn(record) { record.action })
}

fn everything(
  database: pog.Connection,
  after: Int,
) -> List(audit.RecordedAction) {
  let assert Ok(page) = audit.actions(database, after:, limit: 100)
  case list.last(page) {
    Ok(last) -> list.append(page, everything(database, last.id))
    Error(Nil) -> []
  }
}

pub fn a_record_reads_back_as_it_was_written_test() -> Nil {
  use database <- with_db
  let target = fresh("turn")
  let written = action(target)
  assert audit.record_action(database, written) == Ok(Nil)
  assert stored(database, target) == [written]
}

pub fn every_actor_and_outcome_reads_back_test() -> Nil {
  use database <- with_db
  let target = fresh("turn")
  let written =
    list.map(
      [
        #(audit.Engine, audit.Allowed),
        #(audit.Installation, audit.Denied),
        #(audit.Anonymous, audit.Unconfirmed),
      ],
      fn(pair) {
        audit.Action(
          ..action(target),
          actor: pair.0,
          outcome: pair.1,
          on_behalf_of: None,
        )
      },
    )
  list.each(written, fn(action) {
    let assert Ok(Nil) = audit.record_action(database, action)
  })
  assert stored(database, target) == written
}

pub fn records_come_in_id_order_after_a_number_test() -> Nil {
  use database <- with_db
  let target = fresh("turn")
  let assert Ok(Nil) = audit.record_action(database, action(target))
  let assert Ok(Nil) = audit.record_action(database, action(target))
  let assert [first, second] =
    everything(database, 0)
    |> list.filter(fn(record) { record.action.target == target })
  assert first.id < second.id
  let assert Ok([next]) = audit.actions(database, after: first.id, limit: 1)
  assert next.id > first.id
}

pub fn a_record_is_rolled_back_with_the_transaction_of_the_caller_test() -> Nil {
  use database <- with_db
  let target = fresh("turn")
  let outcome =
    storage.transaction(
      database,
      on_failure: fn(_) { Nil },
      run: fn(transaction) {
        let assert Ok(Nil) = audit.record_action(transaction, action(target))
        Error(Nil)
      },
    )
  assert outcome == Error(Nil)
  assert stored(database, target) == []
}

pub fn free_text_is_refused_and_not_repeated_test() -> Nil {
  use database <- with_db
  let target = fresh("turn")
  let text = "Secret words of a person"
  let base = action(target)
  [
    audit.Action(..base, actor: audit.Person(text)),
    audit.Action(..base, on_behalf_of: Some(text)),
    audit.Action(..base, name: text),
    audit.Action(..base, target: text),
    audit.Action(..base, facts: dict.from_list([#(text, audit.Number(1))])),
    audit.Action(..base, facts: dict.from_list([#("x", audit.Code(text))])),
  ]
  |> list.each(fn(refused) {
    let outcome = audit.record_action(database, refused)
    assert result.is_error(outcome)
    assert !string.contains(string.inspect(outcome), "Secret")
  })
  assert stored(database, target) == []
}

fn refused_change(
  change: fn(pog.Connection, String) ->
    Result(pog.Returned(Nil), pog.QueryError),
) -> Nil {
  use database <- with_db
  let target = fresh("turn")
  let assert Ok(Nil) = audit.record_action(database, action(target))
  let outcome = change(database, target)
  assert string.contains(string.inspect(outcome), "audit.action is append-only")
  assert stored(database, target) == [action(target)]
}

pub fn a_record_cannot_be_updated_test() -> Nil {
  refused_change(sql.change_action)
}

pub fn a_record_cannot_be_deleted_test() -> Nil {
  refused_change(sql.delete_action)
}

pub fn the_log_cannot_be_truncated_test() -> Nil {
  refused_change(fn(database, _) { sql.truncate_actions(database) })
}

//// A writer belongs to the whole VM. Never install one in the test runner.

import delegation
import ffi
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/result
import hub/company_people
import hub/support
import people
import pog
import storage
import usage

fn isolated(function: String) -> Nil {
  let command = "exec erl +S 1:1 -pa build/dev/erlang/*/ebin -noshell -eval '
      {ok, _} = application:ensure_all_started(storage),
      hub@writer_fence_postgres_test:" <> function <> "(), halt().'"
  let assert Ok(#(0, _)) =
    ffi.run_executable("/bin/sh", ["-c", command], <<>>, fn(output, bytes) {
      <<output:bits, bytes:bits>>
    })
  Nil
}

// Epoch zero is never a serving writer, even before the first election.
fn stale(tx: pog.Connection) -> Result(Nil, pog.QueryError) {
  pog.query("select jobs.fence('kumonren:0')")
  |> pog.execute(tx)
  |> result.replace(Nil)
}

pub fn a_settlement_losing_leadership_before_flush_is_not_acknowledged_test() -> Nil {
  isolated("check_flush")
}

pub fn check_flush() -> Nil {
  use db <- support.with_database
  let meter = usage.postgres(db)
  let account = support.fresh("account")
  let turn = support.fresh("turn")
  let id = turn <> "/model-1"
  let assert Ok(Nil) = usage.set_budget(meter, account, "all", 1000)
  let assert Ok(usage.Done) =
    usage.reserve(
      meter,
      id,
      turn,
      account,
      "all",
      support.model,
      "digest",
      "test-1",
      100,
      1000,
      10,
      [],
    )
  let assert Ok(Nil) = usage.mark_sent(meter, id)

  // Allow the held maximum to be settled, but refuse the writer once the
  // next transaction can see the charge. The failed flush cannot undo it.
  let checks = process.new_subject()
  storage.install_writer("kumonren:0", fn(tx) {
    let assert Ok(#(cost, 1)) = usage.turn_used(tx, turn, "")
    process.send(checks, cost)
    case cost {
      100 -> Ok(Nil)
      _ -> stale(tx)
    }
  })
  assert usage.settle(meter, id, support.model, 1, 1, 0, 0, 30)
    == Error(usage.TryAgain)
  assert process.receive(checks, 0) == Ok(100)
  assert process.receive(checks, 0) == Ok(30)
  assert usage.turn_used(db, turn, "") == Ok(#(30, 1))
}

pub fn a_stale_writer_can_read_a_snapshot_but_not_change_a_split_test() -> Nil {
  isolated("check_snapshot")
}

pub fn check_snapshot() -> Nil {
  use db <- support.with_database
  let person = company_people.someone(db, "Ann")
  storage.install_writer("kumonren:0", stale)
  assert people.set_language(db, person.id, people.Russian)
    == Error(people.TryAgain("database"))
  let lead = support.fresh("lead")
  let task = delegation.task_id(lead, "split", 0)
  assert delegation.close_seen(db, lead, "split", 0)
    == Error(storage.Unavailable)
  assert delegation.advance(db, task, "first", "next")
    == Error(storage.Unavailable)
  assert delegation.erase_titles(db, [lead]) == Error(storage.Unavailable)
  assert delegation.save_command(
      db,
      lead,
      "key",
      task,
      "first",
      "stop",
      "digest",
      "stopped",
    )
    == Error(storage.Unavailable)

  let assert Ok(Ok(pog.Returned(rows: [True], ..))) =
    storage.snapshot(db, fn(tx) {
      pog.query(
        "select current_setting('transaction_isolation') = 'repeatable read'
        and current_setting('transaction_read_only') = 'on'",
      )
      |> pog.returning(decode.at([0], decode.bool))
      |> pog.execute(tx)
    })
  Nil
}

import gleam/erlang/process
import mattermost
import mattermost/database

/// Runs a pass for `holder` and says whether it ran.
fn ran(store: mattermost.Store, holder: String) -> Bool {
  let inbox = process.new_subject()
  let assert Ok(Nil) =
    mattermost.alone(store, holder, 60_000, fn(_) { process.send(inbox, Nil) })
  process.receive(inbox, within: 0) == Ok(Nil)
}

pub fn one_holder_runs_a_pass_at_a_time_test() -> Nil {
  use store, _ <- database.with_store
  let #(first, second) = #(database.fresh(), database.fresh())
  let assert Ok(Nil) =
    mattermost.alone(store, first, 60_000, fn(keep) {
      assert keep()
      assert !ran(store, second)
      assert keep()
    })
  // It is free again after the pass.
  assert ran(store, second)
}

pub fn a_lease_that_ran_out_passes_to_another_test() -> Nil {
  use store, _ <- database.with_store
  let #(first, second) = #(database.fresh(), database.fresh())
  let assert Ok(Nil) =
    mattermost.alone(store, first, 1, fn(keep) {
      process.sleep(20)
      assert ran(store, second)
      // The other one had it since, so this pass must send no more.
      assert !keep()
    })
  Nil
}

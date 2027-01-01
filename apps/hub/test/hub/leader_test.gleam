import ffi
import gleam/erlang/process
import hub/budget_setting
import hub/config
import hub/leader
import hub/support
import storage
import usage

/// Losing the database before the election costs a hub nothing: it stands again.
pub fn a_hub_stands_for_election_until_it_wins_test() -> Nil {
  let tries = process.new_subject()
  let events = process.new_subject()
  process.spawn(fn() {
    leader.campaign(
      lead: fn() {
        let answer = process.new_subject()
        process.send(tries, answer)
        process.receive_forever(answer)
      },
      work: fn() {
        process.send(events, "work")
        Ok(Nil)
      },
      lost: fn() { process.send(events, "lost") },
    )
  })
  let assert Ok(first) = process.receive(tries, 1000)
  process.send(first, Error(Nil))
  let assert Ok(second) = process.receive(tries, 3000)
  assert process.receive(events, 0) == Error(Nil)
  process.send(second, Ok(Nil))
  assert process.receive(events, 1000) == Ok("work")
  // A leader does not stand again, and nothing is lost while it works.
  assert process.receive(tries, 1500) == Error(Nil)
  assert process.receive(events, 0) == Error(Nil)
}

/// The work of a former leader must not run beside that of its successor.
pub fn a_leader_whose_work_ended_gives_up_test() -> Nil {
  let events = process.new_subject()
  process.spawn(fn() {
    leader.campaign(
      lead: fn() { Ok(Nil) },
      work: fn() {
        process.spawn(fn() {
          process.sleep(50)
          process.kill(process.self())
        })
        Ok(Nil)
      },
      lost: fn() { process.send(events, "lost") },
    )
  })
  assert process.receive(events, 1000) == Ok("lost")
  process.spawn(fn() {
    leader.campaign(
      lead: fn() { Ok(Nil) },
      work: fn() { Error("not started") },
      lost: fn() { process.send(events, "failed") },
    )
  })
  assert process.receive(events, 1000) == Ok("failed")
}

/// After an outage the election, with a connection of its own, may come before
/// the pool of the same hub has one again.
pub fn a_leader_waits_for_its_pool_test() -> Nil {
  use database <- support.with_database
  let config = support.configuration()
  let held = process.new_subject()
  process.spawn(fn() {
    // Nobody else gets the one connection of this pool.
    storage.long_transaction(database, fn(_) { Nil }, fn(_) {
      process.send(held, Nil)
      process.sleep(6000)
      Ok(Nil)
    })
  })
  let assert Ok(Nil) = process.receive(held, 5000)
  assert budget_setting.write(database, config) == Error(usage.TryAgain)

  let events = process.new_subject()
  process.spawn(fn() {
    leader.campaign(
      lead: fn() { Ok(Nil) },
      work: fn() {
        let written = budget_setting.write_when_connected(database, config)
        process.send(events, written)
        written
      },
      lost: fn() { process.send(events, Error(usage.NotSent)) },
    )
  })
  assert process.receive(events, 20_000) == Ok(Ok(Nil))
  assert process.receive(events, 500) == Error(Nil)
}

pub fn a_leader_does_not_repeat_a_refused_budget_test() -> Nil {
  use database <- support.with_database
  let refused = config.Config(..support.configuration(), budget_micro: -1)
  let started = ffi.monotonic_ms()
  let assert Error(usage.Invalid(_)) =
    budget_setting.write_when_connected(database, refused)
  assert ffi.monotonic_ms() - started < 1000
}

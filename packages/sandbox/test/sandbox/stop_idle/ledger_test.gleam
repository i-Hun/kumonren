//// Idle means 100 ms here, and no command takes longer than 1000 ms.

import gleam/result
import sandbox/domain
import sandbox/stop_idle/ledger.{type Ledger}

fn name() -> domain.Name {
  let assert Ok(name) = domain.name("a-1")
  name
}

/// Opened so long ago that no earlier launcher matters.
fn opened() -> Ledger {
  ledger.new(idle_ms: 100, longest_ms: 1000, now: -5000)
}

fn idle(ledger: Ledger, at now: Int) -> Bool {
  ledger.claim(ledger, name(), now:) |> result.is_ok
}

pub fn unused_long_enough_is_idle_test() -> Nil {
  let used = ledger.need(opened(), name(), until: 0)
  assert !idle(used, at: 99)
  assert idle(used, at: 100)
}

pub fn a_running_command_is_never_idle_test() -> Nil {
  let assert Ok(#(running, number)) =
    ledger.begin(opened(), name(), latest: 1000)
  assert !idle(running, at: 999)
  let finished = ledger.finish(running, name(), number, now: 700)
  assert !idle(finished, at: 799)
  assert idle(finished, at: 800)
}

pub fn the_end_of_one_command_does_not_hide_another_test() -> Nil {
  let assert Ok(#(one, first)) = ledger.begin(opened(), name(), latest: 1000)
  let assert Ok(#(two, second)) = ledger.begin(one, name(), latest: 1000)
  let one_left = ledger.finish(two, name(), first, now: 10)
  assert !idle(one_left, at: 900)
  assert idle(ledger.finish(one_left, name(), second, now: 20), at: 120)
}

pub fn a_command_without_a_known_end_counts_until_its_limit_test() -> Nil {
  let assert Ok(#(lost, _)) = ledger.begin(opened(), name(), latest: 1000)
  assert !idle(lost, at: 1099)
  assert idle(lost, at: 1100)
}

pub fn a_new_launcher_waits_for_commands_of_the_old_one_test() -> Nil {
  let fresh = ledger.new(idle_ms: 100, longest_ms: 1000, now: 0)
  assert !idle(fresh, at: 1099)
  assert idle(fresh, at: 1100)
  // A command of ours says nothing about theirs.
  let assert Ok(#(running, number)) = ledger.begin(fresh, name(), latest: 500)
  let finished = ledger.finish(running, name(), number, now: 200)
  assert !idle(finished, at: 1099)
  assert idle(finished, at: 1100)
}

pub fn a_sandbox_that_has_to_start_runs_no_old_command_test() -> Nil {
  let fresh = ledger.new(idle_ms: 100, longest_ms: 1000, now: 0)
  let starting = ledger.starting(fresh, name(), until: 90)
  assert !idle(starting, at: 189)
  assert idle(starting, at: 190)
}

pub fn a_second_start_does_not_hide_a_running_command_test() -> Nil {
  let started = ledger.starting(opened(), name(), until: 90)
  let assert Ok(#(running, _)) = ledger.begin(started, name(), latest: 1000)
  assert !idle(ledger.starting(running, name(), until: 95), at: 999)
}

pub fn no_command_enters_during_a_stop_test() -> Nil {
  let assert Ok(claimed) = ledger.claim(opened(), name(), now: 0)
  assert ledger.is_stopping(claimed, name())
  assert ledger.begin(claimed, name(), latest: 1000)
    == Error(ledger.BeingStopped(name()))
  let released = ledger.release(claimed)
  assert !ledger.is_stopping(released, name())
  let assert Ok(_) = ledger.begin(released, name(), latest: 1000)
  Nil
}

pub fn a_stop_closes_one_sandbox_only_test() -> Nil {
  let assert Ok(other) = domain.name("a-2")
  let assert Ok(claimed) = ledger.claim(opened(), name(), now: 0)
  assert !ledger.is_stopping(claimed, other)
  let assert Ok(_) = ledger.begin(claimed, other, latest: 1000)
  Nil
}

pub fn a_wish_during_a_failed_stop_counts_test() -> Nil {
  let assert Ok(claimed) = ledger.claim(opened(), name(), now: 0)
  let released = ledger.need(claimed, name(), until: 5) |> ledger.release
  assert !idle(released, at: 104)
}

pub fn a_failed_stop_is_tried_again_at_once_test() -> Nil {
  let fresh = ledger.new(idle_ms: 100, longest_ms: 1000, now: 0)
  let starting = ledger.starting(fresh, name(), until: 0)
  let assert Ok(claimed) = ledger.claim(starting, name(), now: 100)
  assert idle(ledger.release(claimed), at: 101)
}

pub fn idle_sandboxes_are_forgotten_test() -> Nil {
  let used = ledger.need(opened(), name(), until: 0)
  let assert Ok(claimed) = ledger.claim(used, name(), now: 100)
  assert ledger.release(claimed) == opened()
}

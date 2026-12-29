//// The door before the sandbox: what is counted, and that it closes.

import engine/commands
import gleam/erlang/process
import gleam/list

pub fn only_commands_with_a_known_outcome_leave_test() -> Nil {
  let door = commands.start(open: 0)
  assert commands.enter(door)
  assert commands.enter(door)
  commands.leave(door)
  assert commands.close(door) == 1
  commands.end(door)
}

pub fn a_closed_door_lets_nothing_in_test() -> Nil {
  let door = commands.start(open: 0)
  assert commands.close(door) == 0
  assert !commands.enter(door)
  assert commands.close(door) == 0
  commands.end(door)
}

/// Whoever got in is counted, whoever is not counted did not get in.
pub fn a_command_that_races_with_the_stop_is_counted_or_refused_test() -> Nil {
  use _ <- list.each(list.repeat(Nil, 50))
  let door = commands.start(open: 0)
  let entered = process.new_subject()
  list.each(list.repeat(Nil, 8), fn(_) {
    process.spawn(fn() { process.send(entered, commands.enter(door)) })
  })
  let open = commands.close(door)
  let let_in =
    list.repeat(Nil, 8)
    |> list.count(fn(_) { process.receive(entered, within: 1000) == Ok(True) })
  assert let_in == open
  commands.end(door)
}

pub fn nothing_is_left_after_the_end_test() -> Nil {
  let door = commands.start(open: 0)
  commands.end(door)
  let asking = process.spawn_unlinked(fn() { commands.enter(door) })
  let monitor = process.monitor(asking)
  let assert Ok(process.ProcessDown(reason: process.Abnormal(_), ..)) =
    process.new_selector()
    |> process.select_specific_monitor(monitor, fn(down) { down })
    |> process.selector_receive(within: 1000)
  Nil
}

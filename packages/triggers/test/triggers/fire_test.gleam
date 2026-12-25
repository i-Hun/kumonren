import gleam/erlang/process
import gleam/option.{type Option, None, Some}
import triggers/domain.{Calendar, Cron, Once, Start}
import triggers/fire/handler.{Due, Store}

fn calendar() -> domain.Calendar(String) {
  Calendar(
    next: fn(_, from) { Ok(from + 60) },
    wall: fn(instant, _) { Ok(instant) },
    instant: fn(wall, _) { Ok(wall) },
    known: fn(_) { Ok(True) },
  )
}

pub fn each_due_trigger_gets_a_run_and_its_next_start_test() -> Nil {
  let moved = process.new_subject()
  let store =
    Store(
      take: fn(_) {
        Ok([
          Due("once", Once(10), Start(10, 10)),
          Due("often", Cron("m", "UTC"), Start(20, 20)),
        ])
      },
      add_run: fn(_, _) { Ok(Nil) },
      move_on: fn(id, next: Option(domain.Start)) {
        process.send(moved, #(id, next))
        Ok(Nil)
      },
    )
  assert handler.handle(store, calendar(), now: 1000) == Ok(2)
  assert process.receive(moved, 0) == Ok(#("once", None))
  // From now, not from the time that was missed.
  assert process.receive(moved, 0) == Ok(#("often", Some(Start(1060, 1060))))
}

pub fn a_failure_of_the_store_is_the_failure_of_the_pass_test() -> Nil {
  let store =
    Store(
      take: fn(_) { Error("away") },
      add_run: fn(_, _) { Ok(Nil) },
      move_on: fn(_, _) { Ok(Nil) },
    )
  assert handler.handle(store, calendar(), now: 1) == Error("away")
}

import gleam/option.{Some}
import triggers/domain.{Cron, Start}
import triggers/starts.{Calendar}

fn calendar() -> starts.Calendar(String) {
  Calendar(
    next: fn(_, from) { Ok(from / 60 * 60 + 60) },
    wall: fn(instant, _) { Ok(instant) },
    instant: fn(wall, _) { Ok(wall) },
    known: fn(_) { Ok(True) },
  )
}

pub fn a_delayed_run_reschedules_after_now_not_after_the_missed_start_test() -> Nil {
  assert starts.after_run(calendar(), Cron("* * * * *", "UTC"), 1000)
    == Ok(Some(Start(1020, 1021)))
}

import gleam/result
import gleam/string
import jobs/domain.{Timing, Worker}

fn worker(queue: String, lease_seconds: Int, idle_ms: Int) -> domain.Worker {
  Worker(queue:, lease_seconds:, idle_ms:, run: fn(_) { domain.Done })
}

fn job(queue: String, key: String) -> Result(Nil, domain.Invalid) {
  domain.new_job(queue:, key:, payload: "", attempts: 1)
  |> result.replace(Nil)
}

pub fn nil_is_not_an_oban_queue_test() -> Nil {
  assert job("nil", "k") == Error(domain.InvalidQueue)
  assert domain.timing([worker("nil", 2, 1)]) == Error(domain.WrongQueueName)
}

pub fn names_have_a_limit_test() -> Nil {
  assert job(string.repeat("q", 127), string.repeat("k", 200)) == Ok(Nil)
  assert job(string.repeat("q", 128), "k") == Error(domain.InvalidQueue)
  assert job("q", string.repeat("k", 201)) == Error(domain.InvalidKey)
}

/// PostgreSQL counts code points: this queue has 64 letters, but 128 of them.
pub fn a_letter_of_two_code_points_counts_twice_test() -> Nil {
  assert job(string.repeat("e\u{0301}", 64), "k") == Error(domain.InvalidQueue)
}

pub fn pause_grows_with_every_attempt_test() -> Nil {
  assert domain.pause_seconds(1) == 2
  assert domain.pause_seconds(2) == 4
  assert domain.pause_seconds(8) == 256
}

pub fn long_pause_has_a_limit_test() -> Nil {
  assert domain.pause_seconds(9) == 300
  assert domain.pause_seconds(60) == 300
}

pub fn attempt_ends_a_second_before_its_lease_test() -> Nil {
  assert domain.attempt_limit_ms(worker("a", 30, 100)) == 29_000
  assert domain.remaining_ms(3000, 2500) == 500
  assert domain.remaining_ms(3000, 3500) == 0
}

pub fn longest_lease_and_shortest_pause_set_the_timing_test() -> Nil {
  assert domain.timing([worker("a", 10, 700), worker("b", 40, 900)])
    == Ok(Timing(
      rescue_after_ms: 40_000,
      rescue_every_ms: 20_000,
      look_every_ms: 700,
    ))
}

pub fn orphans_are_looked_for_every_minute_or_more_often_test() -> Nil {
  let assert Ok(timing) = domain.timing([worker("a", 3600, 500)])
  assert timing.rescue_after_ms == 3_600_000
  assert timing.rescue_every_ms == 60_000
}

pub fn wrong_workers_are_refused_test() -> Nil {
  let good = worker("a", 2, 1)
  assert domain.timing([]) == Error(domain.NoWorkers)
  assert domain.timing([good, worker("b", 2, 1), good])
    == Error(domain.SharedQueue("a"))
  assert domain.timing([good, worker("", 2, 1)]) == Error(domain.WrongQueueName)
  assert domain.timing([good, worker("b", 1, 1)])
    == Error(domain.LeaseTooShort("b"))
  assert domain.timing([worker("b", 2, 0)]) == Error(domain.NoPause("b"))
}

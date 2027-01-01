import gleam/erlang/process
import gleam/otp/static_supervisor as supervisor
import launcher/replicas
import metrics

pub fn the_time_has_the_six_digits_of_kubernetes_test() -> Nil {
  assert replicas.time(0) == "1970-01-01T00:00:00.000000Z"
  assert replicas.time(1_700_000_000_042) == "2023-11-14T22:13:20.042000Z"
}

/// What the order of a stop is made of.
type Step {
  Retired
  Left
  CommandEnded
  Stopped
}

/// The next launcher works as soon as this one has left.
pub fn a_stop_retires_then_leaves_then_waits_for_commands_test() -> Nil {
  let tally = metrics.tally()
  let assert Ok(_) =
    supervisor.new(supervisor.OneForOne)
    |> supervisor.add(metrics.supervised(tally))
    |> supervisor.start
  let steps = process.new_subject()
  let begun = process.new_subject()
  process.spawn(fn() {
    use <- replicas.counted(tally)
    process.send(begun, Nil)
    process.sleep(300)
    process.send(steps, CommandEnded)
  })
  let assert Ok(Nil) = process.receive(begun, 1000)
  process.spawn(fn() {
    replicas.stop(
      tally,
      fn() { process.send(steps, Retired) },
      fn() { process.send(steps, Left) },
      within_ms: 5000,
    )
    process.send(steps, Stopped)
  })
  assert process.receive(steps, 1000) == Ok(Retired)
  assert process.receive(steps, 1000) == Ok(Left)
  assert process.receive(steps, 1000) == Ok(CommandEnded)
  assert process.receive(steps, 1000) == Ok(Stopped)
}

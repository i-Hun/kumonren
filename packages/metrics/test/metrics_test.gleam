import gleam/option.{None, Some}
import gleam/otp/static_supervisor as supervisor
import gleeunit
import metrics

pub fn main() -> Nil {
  gleeunit.main()
}

pub fn values_are_written_as_prometheus_reads_them_test() -> Nil {
  let families = [
    metrics.Family("kumonren_turns", "Turns.", metrics.Gauge, [
      metrics.Sample([#("state", "queued")], 2),
      metrics.Sample([#("state", "failed")], 0),
    ]),
    metrics.single("kumonren_errors_total", "Errors.", metrics.Counter, 7),
  ]
  assert metrics.render(families) == "# HELP kumonren_turns Turns.
# TYPE kumonren_turns gauge
kumonren_turns{state=\"queued\"} 2
kumonren_turns{state=\"failed\"} 0
# HELP kumonren_errors_total Errors.
# TYPE kumonren_errors_total counter
kumonren_errors_total 7
"
}

pub fn only_readiness_follows_the_check_test() -> Nil {
  let broken = fn() { False }
  let nothing = fn() { [] }
  assert metrics.answer("/healthz", nothing, broken) == #(200, "ok\n")
  assert metrics.answer("/readyz", nothing, broken).0 == 503
  assert metrics.answer("/readyz", nothing, fn() { True }).0 == 200
  assert metrics.answer("/metrics", nothing, broken) == #(200, "")
  assert metrics.answer("/", nothing, broken).0 == 404
}

pub fn a_tally_adds_and_sets_test() -> Nil {
  let tally = metrics.tally()
  let assert Ok(_) =
    supervisor.new(supervisor.OneForOne)
    |> supervisor.add(metrics.supervised(tally))
    |> supervisor.start
  metrics.add(tally, "errors", 2)
  metrics.add(tally, "errors", 3)
  metrics.set(tally, "up", to: 1)
  let values = metrics.read(tally)
  assert metrics.value(values, "errors") == 5
  assert metrics.value(values, "up") == 1
  assert metrics.value(values, "unknown") == 0
}

pub fn the_port_is_off_without_the_variable_test() -> Nil {
  assert metrics.port(None) == Ok(None)
  assert metrics.port(Some("9464")) == Ok(Some(9464))
  assert metrics.port(Some("70000")) == Error(metrics.InvalidPort)
  assert metrics.port(Some("metrics")) == Error(metrics.InvalidPort)
}

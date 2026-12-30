import gleam/json
import gleam/option.{None, Some}
import gleam/otp/static_supervisor as supervisor
import gleam/string
import sandbox
import sandbox/domain
import sandbox/kubernetes/status
import sandbox/ports.{Driver}
import sandbox/support
import sandbox_diagnostics

/// What a program may print reaches the pod as messages and unknown words.
const secret = "kumonren-secret-marker"

fn pod(statuses: String) -> String {
  "{\"status\":{\"phase\":\"Failed\",\"reason\":\""
  <> secret
  <> "\",\"message\":\""
  <> secret
  <> "\",\"containerStatuses\":["
  <> statuses
  <> "]}}"
}

pub fn only_known_words_numbers_and_times_are_read_test() -> Nil {
  let one =
    "{\"restartCount\":2,\"state\":{\"terminated\":{\"exitCode\":137,"
    <> "\"reason\":\"OOMKilled\",\"message\":\""
    <> secret
    <> "\",\"finishedAt\":\"2026-01-31T12:00:00Z\",\"containerID\":\""
    <> secret
    <> "\"}},\"lastState\":{\"terminated\":{\"exitCode\":1,\"signal\":9,"
    <> "\"reason\":\""
    <> secret
    <> "\",\"finishedAt\":\""
    <> secret
    <> "\"}}}"
  assert status.read_instance(pod(one))
    == Ok(domain.Instance(
      phase: "Failed",
      reason: Some("Other"),
      restarts: 2,
      container: domain.Ended(domain.End(
        reason: Some("OOMKilled"),
        exit_code: 137,
        signal: None,
        finished_at: Some("2026-01-31T12:00:00Z"),
      )),
      last_end: Some(domain.End(
        reason: Some("Other"),
        exit_code: 1,
        signal: Some(9),
        finished_at: None,
      )),
    ))
}

pub fn a_pod_without_a_container_status_reports_none_test() -> Nil {
  let assert Ok(instance) =
    status.read_instance("{\"status\":{\"phase\":\"Pending\"}}")
  assert instance
    == domain.Instance("Pending", None, 0, domain.Unreported, None)
  let waiting =
    "{\"state\":{\"waiting\":{\"reason\":\"ImagePullBackOff\"}},\"lastState\":{}}"
  let assert Ok(instance) = status.read_instance(pod(waiting))
  assert instance.container == domain.Waiting(Some("ImagePullBackOff"))
  assert instance.last_end == None
}

pub fn a_stop_keeps_the_instance_and_a_removal_forgets_it_test() -> Nil {
  let world = support.world(domain.Broken)
  let instance =
    domain.Instance(
      "Failed",
      None,
      0,
      domain.Ended(domain.End(Some("Error"), 2, None, None)),
      None,
    )
  let plain =
    Driver(..world.driver, diagnose: fn(_) { Ok(domain.Seen(instance)) })
  let #(driver, history, child) = sandbox_diagnostics.remembering(plain)
  let assert Ok(_) =
    supervisor.new(supervisor.OneForOne)
    |> supervisor.add(child)
    |> supervisor.start

  let told = fn() {
    let assert Ok(report) =
      sandbox_diagnostics.read(driver, history, name: "ann")
    json.to_string(sandbox_diagnostics.to_json(report))
  }
  assert string.contains(told(), "\"previous\":null")
  let assert Ok(Nil) = sandbox.stop(driver, name: "ann")
  let after = told()
  assert string.contains(after, "\"previous\":{\"phase\":\"Failed\"")
  assert string.contains(after, "\"exit_code\":2")
  let assert Ok(Nil) = sandbox.remove(driver, name: "ann")
  assert string.contains(told(), "\"previous\":null")
}

pub fn a_stop_of_a_healthy_instance_keeps_the_earlier_end_test() -> Nil {
  let world = support.world(domain.Broken)
  let ended =
    domain.Instance(
      "Failed",
      None,
      0,
      domain.Ended(domain.End(Some("OOMKilled"), 137, None, None)),
      None,
    )
  let healthy = domain.Instance("Running", None, 0, domain.Alive(None), None)
  // The first stop finds the broken one, the second a healthy one.
  let plain =
    Driver(..world.driver, diagnose: fn(name) {
      case world.driver.state(name) {
        Ok(domain.Broken) -> Ok(domain.Seen(ended))
        Ok(domain.Absent)
        | Ok(domain.Running)
        | Ok(domain.Changing)
        | Ok(domain.Stopped)
        | Error(_) -> Ok(domain.Seen(healthy))
      }
    })
  let #(driver, history, child) = sandbox_diagnostics.remembering(plain)
  let assert Ok(_) =
    supervisor.new(supervisor.OneForOne)
    |> supervisor.add(child)
    |> supervisor.start
  let assert Ok(name) = domain.name("ann")
  let assert Ok(Nil) = driver.stop(name)
  let assert Ok(Nil) = driver.stop(name)
  let assert Ok(report) = sandbox_diagnostics.read(driver, history, name: "ann")
  assert string.contains(
    json.to_string(sandbox_diagnostics.to_json(report)),
    "\"previous\":{\"phase\":\"Failed\"",
  )
}

pub fn a_driver_without_evidence_says_so_test() -> Nil {
  let world = support.world(domain.Running)
  let #(driver, history, child) = sandbox_diagnostics.remembering(world.driver)
  let assert Ok(_) =
    supervisor.new(supervisor.OneForOne)
    |> supervisor.add(child)
    |> supervisor.start
  let assert Ok(report) = sandbox_diagnostics.read(driver, history, name: "ann")
  assert json.to_string(sandbox_diagnostics.to_json(report))
    == "{\"state\":\"running\",\"recorded\":false,\"current\":null,\"previous\":null}"
  assert sandbox_diagnostics.read(driver, history, name: "Not A Name")
    == Error(sandbox.InvalidName)
}

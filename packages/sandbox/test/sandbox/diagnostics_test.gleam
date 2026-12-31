import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/otp/static_supervisor as supervisor
import gleam/string
import sandbox
import sandbox/domain
import sandbox/kubernetes/status
import sandbox/ports.{type Driver, Driver}
import sandbox/support
import sandbox/words
import sandbox_diagnostics
import sandbox_report

/// What a program may print reaches the pod as messages and unknown words.
const secret = "kumonren-secret-marker"

fn pod(statuses: String) -> String {
  "{\"metadata\":{\"uid\":\"u-1\"},\"status\":{\"phase\":\"Failed\",\"reason\":\""
  <> secret
  <> "\",\"message\":\""
  <> secret
  <> "\",\"containerStatuses\":["
  <> statuses
  <> "]}}"
}

fn shown(body: String) -> String {
  let assert Ok(#(_, instance)) = status.read_instance(body)
  sandbox_report.to_json(sandbox_report.Report(
    state: domain.Broken,
    recorded: True,
    current: Some(instance),
    previous: None,
  ))
  |> json.to_string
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
  let assert Ok(#(uid, _)) = status.read_instance(pod(one))
  assert uid == "u-1"
  let told = shown(pod(one))
  assert !string.contains(told, secret)
  assert string.contains(
    told,
    "\"phase\":\"Failed\",\"reason\":\"Other\",\"restarts\":2",
  )
  assert string.contains(
    told,
    "\"reason\":\"OOMKilled\",\"exit_code\":137,\"signal\":null,"
      <> "\"finished_at\":\"2026-01-31T12:00:00Z\"",
  )
  assert string.contains(
    told,
    "\"last_end\":{\"reason\":\"Other\",\"exit_code\":1,\"signal\":9,"
      <> "\"finished_at\":null}",
  )
}

/// What Kubernetes leaves out is unknown, and a zero that it says is zero.
pub fn what_is_not_said_is_not_zero_test() -> Nil {
  let none = shown(pod(""))
  assert string.contains(none, "\"restarts\":null")
  let two = shown(pod("{\"restartCount\":1},{\"restartCount\":1}"))
  assert string.contains(two, "\"restarts\":null")
  assert string.contains(two, "\"state\":\"unreported\"")
  let ended = shown(pod("{\"state\":{\"terminated\":{}}}"))
  assert string.contains(ended, "\"restarts\":null")
  assert string.contains(ended, "\"exit_code\":null")
  let zero =
    shown(pod(
      "{\"restartCount\":0,\"state\":{\"terminated\":{\"exitCode\":0}}}",
    ))
  assert string.contains(zero, "\"restarts\":0")
  assert string.contains(zero, "\"exit_code\":0")
}

/// Kubernetes also writes `null` for a time that it does not know.
pub fn a_time_that_is_null_is_unknown_test() -> Nil {
  let ended =
    shown(pod(
      "{\"state\":{\"terminated\":{\"exitCode\":1,\"startedAt\":null,"
      <> "\"finishedAt\":null}}}",
    ))
  assert string.contains(ended, "\"exit_code\":1")
  assert string.contains(ended, "\"finished_at\":null")
  let alive = shown(pod("{\"state\":{\"running\":{\"startedAt\":null}}}"))
  assert string.contains(alive, "\"state\":\"running\"")
}

pub fn only_a_moment_that_exists_is_a_time_test() -> Nil {
  assert words.time("2028-02-29T23:59:60Z") != None
  use text <- list.each([
    "2026-02-29T00:00:00Z", "2026-13-01T00:00:00Z", "2026-00-10T00:00:00Z",
    "2026-04-31T00:00:00Z", "2026-01-01T24:00:00Z", "2026-01-01T00:60:00Z",
    "2026-01-01 00:00:00Z", "+026-01-01T00:00:00Z", secret,
  ])
  assert words.time(text) == None
}

fn ended(uid: String, code: Int) -> domain.Evidence {
  domain.Seen(
    uid,
    words.Instance(
      words.phase("Failed"),
      None,
      Some(0),
      words.Ended(words.End(None, Some(code), None, None)),
      None,
    ),
  )
}

fn healthy(uid: String) -> domain.Evidence {
  domain.Seen(
    uid,
    words.Instance(
      words.phase("Running"),
      None,
      Some(0),
      words.Alive(None),
      None,
    ),
  )
}

/// The driver with what it now shows.
fn showing(driver: Driver, evidence: domain.Evidence) -> Driver {
  Driver(..driver, diagnose: fn(_) { Ok(domain.Look(domain.Broken, evidence)) })
}

/// A remembering driver over `plain`, and what is told of `ann` by any driver.
fn started(
  plain: Driver,
) -> #(Driver, fn(Driver) -> String, sandbox_diagnostics.History) {
  let #(driver, history, child) = sandbox_diagnostics.remembering(plain)
  let assert Ok(_) =
    supervisor.new(supervisor.OneForOne)
    |> supervisor.add(child)
    |> supervisor.start
  let told = fn(now) {
    let assert Ok(report) = sandbox_diagnostics.read(now, history, name: "ann")
    json.to_string(sandbox_diagnostics.to_json(report))
  }
  #(driver, told, history)
}

pub fn a_stop_keeps_the_instance_and_a_removal_forgets_it_test() -> Nil {
  let world = support.world(domain.Broken)
  let plain = showing(world.driver, ended("u-1", 2))
  let #(driver, told, _) = started(plain)
  let later = showing(driver, healthy("u-2"))
  assert string.contains(told(later), "\"previous\":null")
  let assert Ok(Nil) = sandbox.stop(driver, name: "ann")
  let after = told(later)
  assert string.contains(after, "\"previous\":{\"phase\":\"Failed\"")
  assert string.contains(after, "\"exit_code\":2")
  // While it is still there, it is not the one before itself.
  assert string.contains(told(driver), "\"previous\":null")
  let assert Ok(Nil) = sandbox.remove(driver, name: "ann")
  assert string.contains(told(later), "\"previous\":null")
}

pub fn a_stop_that_fails_keeps_nothing_test() -> Nil {
  let world = support.world(domain.Broken)
  let plain =
    Driver(..showing(world.driver, ended("u-1", 2)), stop: fn(_) {
      Error(ports.Unavailable("no answer"))
    })
  let #(driver, told, _) = started(plain)
  let assert Error(_) = sandbox.stop(driver, name: "ann")
  assert string.contains(
    told(showing(driver, healthy("u-2"))),
    "\"previous\":null",
  )
}

/// The removal comes between the look and the writing of a stop.
pub fn a_stop_under_way_does_not_bring_back_a_removed_one_test() -> Nil {
  let world = support.world(domain.Broken)
  let name = domain.name("ann")
  let assert Ok(name) = name
  let looked = process.new_subject()
  let plain =
    Driver(..showing(world.driver, ended("u-1", 2)), stop: fn(_) {
      let go = process.new_subject()
      process.send(looked, go)
      let assert Ok(Nil) = process.receive(go, 2000)
      Ok(Nil)
    })
  let #(driver, told, _) = started(plain)
  let done = process.new_subject()
  process.spawn(fn() { process.send(done, driver.stop(name)) })
  let assert Ok(go) = process.receive(looked, 2000)
  let assert Ok(Nil) = driver.remove(name)
  process.send(go, Nil)
  let assert Ok(Ok(Nil)) = process.receive(done, 2000)
  assert string.contains(
    told(showing(driver, healthy("u-2"))),
    "\"previous\":null",
  )
}

/// What the idle watch and a start over a broken sandbox do: both stop it
/// through the same driver, and a healthy one later leaves the record.
pub fn a_stop_of_a_healthy_instance_keeps_the_earlier_end_test() -> Nil {
  let world = support.world(domain.Broken)
  let #(driver, told, _) = started(showing(world.driver, ended("u-1", 137)))
  let assert Ok(name) = domain.name("ann")
  let assert Ok(Nil) = driver.stop(name)
  let replaced =
    Driver(..driver, diagnose: fn(_) {
      Ok(domain.Look(domain.Running, healthy("u-2")))
    })
  assert string.contains(told(replaced), "\"exit_code\":137")
  let assert Ok(Nil) = driver.stop(name)
  assert string.contains(told(replaced), "\"exit_code\":137")
}

pub fn a_driver_without_evidence_says_so_test() -> Nil {
  let world = support.world(domain.Running)
  let #(driver, told, history) = started(world.driver)
  assert told(driver)
    == "{\"state\":\"running\",\"recorded\":false,\"current\":null,\"previous\":null}"
  assert sandbox_diagnostics.read(driver, history, name: "Not A Name")
    == Error(sandbox.InvalidName)
}

pub fn a_report_is_read_as_it_was_written_test() -> Nil {
  let written = shown(pod("{\"state\":{\"waiting\":{\"reason\":\"x\"}}}"))
  let assert Ok(read) = json.parse(written, sandbox_report.decoder())
  assert json.to_string(sandbox_report.to_json(read)) == written
  let odd = string.replace(written, "\"broken\"", "\"odd\"")
  let assert Error(_) = json.parse(odd, sandbox_report.decoder())
  Nil
}

import gleam/list
import gleam/option.{type Option, None, Some}
import sandbox/catalog
import sandbox/domain
import sandbox/kubernetes/api.{Answer}
import sandbox/kubernetes/status.{type Claim, type Pod, Claim, Pod}
import sandbox/ports

const claim = Some(Claim(deleting: False))

fn pod(phase: String, container: status.Container) -> Option(Pod) {
  Some(Pod(deleting: False, phase:, container:, read_only: True))
}

pub fn state_table_test() -> Nil {
  let ready = pod("Running", status.Ready)
  let deleting = Some(Pod(True, "Running", status.Ready, True))
  let going = Some(Claim(deleting: True))
  let check = fn(pod: Option(Pod), claim: Option(Claim), wanted) {
    assert status.state(pod, claim) == wanted
  }
  check(None, None, domain.Absent)
  check(None, claim, domain.Stopped)
  check(ready, claim, domain.Running)
  check(deleting, claim, domain.Changing)
  check(deleting, None, domain.Changing)
  check(None, going, domain.Changing)
  check(deleting, going, domain.Changing)
  // The disk waits for the end of a pod that nobody ends.
  check(ready, going, domain.Broken)
  check(pod("Pending", status.Waiting), going, domain.Broken)
  // Its disk is gone. A stop and a start make both again.
  check(ready, None, domain.Broken)
  check(pod("Pending", status.Waiting), None, domain.Broken)
  check(pod("Succeeded", status.Terminated), claim, domain.Broken)
  check(pod("Failed", status.Terminated), claim, domain.Broken)
  check(pod("Running", status.Terminated), claim, domain.Broken)
  check(pod("Running", status.Waiting), claim, domain.Changing)
  check(pod("Pending", status.Waiting), claim, domain.Changing)
  check(pod("Unknown", status.Ready), claim, domain.Changing)
}

pub fn a_pod_of_an_older_launcher_is_replaced_test() -> Nil {
  let old = fn(deleting, container) {
    Some(Pod(deleting:, phase: "Running", container:, read_only: False))
  }
  // A stop and a start make it again, with its disk. Until then it runs nothing.
  assert status.state(old(False, status.Ready), claim) == domain.Broken
  assert status.state(old(False, status.Waiting), claim) == domain.Broken
  assert status.state(old(True, status.Ready), claim) == domain.Changing
}

fn answer(metadata: String, security: String, status: String) -> String {
  "{\"metadata\":{"
  <> metadata
  <> "},\"spec\":{\"containers\":[{\"name\":\"sandbox\""
  <> security
  <> "}]},\"status\":{"
  <> status
  <> "}}"
}

pub fn only_a_read_only_root_counts_test() -> Nil {
  let read = fn(security) {
    let assert Ok(pod) = status.read_pod(answer("", security, ""))
    pod.read_only
  }
  assert read(",\"securityContext\":{\"readOnlyRootFilesystem\":true}")
  assert !read(",\"securityContext\":{\"readOnlyRootFilesystem\":false}")
  assert !read(",\"securityContext\":{}")
  assert !read("")
}

pub fn pod_is_read_from_the_answer_test() -> Nil {
  let read = fn(metadata, status) {
    let security = ",\"securityContext\":{\"readOnlyRootFilesystem\":true}"
    status.read_pod(answer(metadata, security, status))
  }
  let started = "\"name\":\"sandbox\",\"state\":{\"running\":{}}"
  let running = fn(ready) {
    "\"phase\":\"Running\",\"containerStatuses\":[{\"ready\":"
    <> ready
    <> ","
    <> started
    <> "}]"
  }
  assert read("", running("true"))
    == Ok(Pod(False, "Running", status.Ready, True))
  assert read("", running("false"))
    == Ok(Pod(False, "Running", status.Waiting, True))
  assert read("\"deletionTimestamp\":\"2026-12-22T00:00:00Z\"", running("true"))
    == Ok(Pod(True, "Running", status.Ready, True))
  assert read(
      "",
      "\"phase\":\"Running\",\"containerStatuses\":[{\"ready\":false,"
        <> "\"state\":{\"terminated\":{\"exitCode\":137}}}]",
    )
    == Ok(Pod(False, "Running", status.Terminated, True))
  // A new pod has no status of its container yet.
  assert read("", "\"phase\":\"Pending\"")
    == Ok(Pod(False, "Pending", status.Waiting, True))
  assert status.read_pod("{}") == Error(Nil)
  assert status.read_pod("<html>") == Error(Nil)
}

pub fn claim_is_read_from_the_answer_test() -> Nil {
  assert status.read_claim("{\"metadata\":{\"name\":\"a\"}}")
    == Ok(Claim(False))
  assert status.read_claim("{\"metadata\":{\"deletionTimestamp\":\"now\"}}")
    == Ok(Claim(True))
  assert status.read_claim("[]") == Error(Nil)
}

pub fn refusals_keep_the_reason_of_kubernetes_test() -> Nil {
  let body = "{\"kind\":\"Status\",\"message\":\"exceeded quota\"}"
  assert status.refusal(Answer(403, body))
    == ports.Refused("Kubernetes 403: exceeded quota")
  assert status.refusal(Answer(422, body))
    == ports.Refused("Kubernetes 422: exceeded quota")
  assert status.refusal(Answer(401, "no"))
    == ports.Refused("Kubernetes 401: no reason given")
}

pub fn a_busy_or_silent_server_is_unavailable_test() -> Nil {
  let body = "{\"message\":\"later\"}"
  let unavailable = fn(status) {
    status.refusal(Answer(status, body))
    == ports.Unavailable("Kubernetes " <> code(status) <> ": later")
  }
  assert unavailable(429)
  assert unavailable(500)
  assert unavailable(503)
  assert status.failure(api.NoAnswer("closed"))
    == ports.Unavailable("Kubernetes: closed")
  let assert ports.Refused(_) = status.failure(api.NoToken)
  Nil
}

fn code(status: Int) -> String {
  case status {
    429 -> "429"
    500 -> "500"
    _ -> "503"
  }
}

pub fn a_refused_command_did_not_run_test() -> Nil {
  assert status.command_failure(api.NotUpgraded(Answer(404, "{}")))
    == ports.NotRunning
  assert status.command_failure(
      api.NotUpgraded(Answer(403, "{\"message\":\"no\"}")),
    )
    == ports.Refused("Kubernetes 403: no")
  assert status.command_failure(api.NotConnected(api.NoAnswer("closed")))
    == ports.Unavailable("Kubernetes: closed")
  assert status.command_failure(api.Lost)
    == ports.Unavailable("the command ended without a result")
}

pub fn listed_pods_are_awake_until_they_are_deleted_test() -> Nil {
  let pod = fn(name, more) {
    "{\"metadata\":{\"name\":\"sandbox-"
    <> name
    <> "\",\"labels\":{\"kumonren.dev/sandbox\":\""
    <> name
    <> "\"}"
    <> more
    <> "},\"status\":{\"phase\":\"Pending\"}}"
  }
  let leaving = ",\"deletionTimestamp\":\"2026-12-23T00:00:00Z\""
  let body =
    "{\"items\":[" <> pod("a-1", "") <> "," <> pod("a-2", leaving) <> "]}"
  let assert Ok(name) = domain.name("a-1")
  assert status.read_awake(body) == Ok([name])
  assert status.read_awake("{\"items\":[]}") == Ok([])
  assert status.read_awake("{}") == Error(Nil)
}

pub fn a_pod_tells_what_it_was_made_with_test() -> Nil {
  let security = ",\"securityContext\":{\"readOnlyRootFilesystem\":true}"
  let read = fn(metadata) {
    status.read_made(answer(metadata, security, "\"phase\":\"Pending\""))
  }
  assert read("\"labels\":{\"kumonren.dev/image\":\"data\"}")
    == Ok(Some(catalog.Made(Some("data"), None)))
  assert read("") == Ok(Some(catalog.Made(None, None)))
  assert read("\"deletionTimestamp\":\"2026-01-01T00:00:00Z\"") == Ok(None)
  assert status.read_made("{}") == Error(Nil)
}

/// The next start replaces it, so it must not refuse another image.
pub fn a_dead_pod_was_made_with_nothing_test() -> Nil {
  let read_only = ",\"securityContext\":{\"readOnlyRootFilesystem\":true}"
  let labels = "\"labels\":{\"kumonren.dev/image\":\"data\"}"
  let terminated =
    "\"phase\":\"Running\",\"containerStatuses\":[{\"ready\":false,"
    <> "\"state\":{\"terminated\":{}}}]"
  use #(security, phase) <- list.each([
    #(read_only, "\"phase\":\"Succeeded\""),
    #(read_only, "\"phase\":\"Failed\""),
    #(read_only, terminated),
    #("", "\"phase\":\"Running\""),
  ])
  assert status.read_made(answer(labels, security, phase)) == Ok(None)
}

import gleam/option.{type Option, None, Some}
import sandbox/domain
import sandbox/kubernetes/api.{Answer}
import sandbox/kubernetes/status.{type Claim, type Pod, Claim, Pod}
import sandbox/ports

const claim = Some(Claim(deleting: False))

fn pod(phase: String, container: status.Container) -> Option(Pod) {
  Some(Pod(deleting: False, phase:, container:))
}

pub fn state_table_test() {
  let ready = pod("Running", status.Ready)
  let deleting = Some(Pod(True, "Running", status.Ready))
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

pub fn pod_is_read_from_the_answer_test() {
  let read = fn(metadata, status) {
    status.read_pod(
      "{\"metadata\":{" <> metadata <> "},\"status\":{" <> status <> "}}",
    )
  }
  let started = "\"name\":\"sandbox\",\"state\":{\"running\":{}}"
  let running = fn(ready) {
    "\"phase\":\"Running\",\"containerStatuses\":[{\"ready\":"
    <> ready
    <> ","
    <> started
    <> "}]"
  }
  assert read("", running("true")) == Ok(Pod(False, "Running", status.Ready))
  assert read("", running("false")) == Ok(Pod(False, "Running", status.Waiting))
  assert read("\"deletionTimestamp\":\"2026-12-22T00:00:00Z\"", running("true"))
    == Ok(Pod(True, "Running", status.Ready))
  assert read(
      "",
      "\"phase\":\"Running\",\"containerStatuses\":[{\"ready\":false,"
        <> "\"state\":{\"terminated\":{\"exitCode\":137}}}]",
    )
    == Ok(Pod(False, "Running", status.Terminated))
  // A new pod has no status of its container yet.
  assert read("", "\"phase\":\"Pending\"")
    == Ok(Pod(False, "Pending", status.Waiting))
  assert status.read_pod("{}") == Error(Nil)
  assert status.read_pod("<html>") == Error(Nil)
}

pub fn claim_is_read_from_the_answer_test() {
  assert status.read_claim("{\"metadata\":{\"name\":\"a\"}}")
    == Ok(Claim(False))
  assert status.read_claim("{\"metadata\":{\"deletionTimestamp\":\"now\"}}")
    == Ok(Claim(True))
  assert status.read_claim("[]") == Error(Nil)
}

pub fn refusals_keep_the_reason_of_kubernetes_test() {
  let body = "{\"kind\":\"Status\",\"message\":\"exceeded quota\"}"
  assert status.refusal(Answer(403, body))
    == ports.Refused("Kubernetes 403: exceeded quota")
  assert status.refusal(Answer(422, body))
    == ports.Refused("Kubernetes 422: exceeded quota")
  assert status.refusal(Answer(401, "no"))
    == ports.Refused("Kubernetes 401: no reason given")
}

pub fn a_busy_or_silent_server_is_unavailable_test() {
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
}

fn code(status: Int) -> String {
  case status {
    429 -> "429"
    500 -> "500"
    _ -> "503"
  }
}

pub fn a_refused_command_did_not_run_test() {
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

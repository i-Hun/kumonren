import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import sandbox/domain
import sandbox/kubernetes/api.{Answer}
import sandbox/kubernetes/status.{
  type Claim, type Pod, Claim, Deleting, NotDeleted, Pod, ReadOnlyRoot,
  WritableRoot,
}
import sandbox/ports

const claim = Some(Claim(deletion: NotDeleted))

fn pod(phase: String, container: status.Container) -> Option(Pod) {
  Some(Pod(deletion: NotDeleted, phase:, container:, root: ReadOnlyRoot))
}

pub fn state_table_test() -> Nil {
  let ready = pod("Running", status.Ready)
  let deleting = Some(Pod(Deleting, "Running", status.Ready, ReadOnlyRoot))
  let going = Some(Claim(deletion: Deleting))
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
  let old = fn(deletion, container) {
    Some(Pod(deletion:, phase: "Running", container:, root: WritableRoot))
  }
  // A stop and a start make it again, with its disk. Until then it runs nothing.
  assert status.state(old(NotDeleted, status.Ready), claim) == domain.Broken
  assert status.state(old(NotDeleted, status.Waiting), claim) == domain.Broken
  assert status.state(old(Deleting, status.Ready), claim) == domain.Changing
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
    pod.root
  }
  assert read(",\"securityContext\":{\"readOnlyRootFilesystem\":true}")
    == ReadOnlyRoot
  assert read(",\"securityContext\":{\"readOnlyRootFilesystem\":false}")
    == WritableRoot
  assert read(",\"securityContext\":{}") == WritableRoot
  assert read("") == WritableRoot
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
    == Ok(Pod(NotDeleted, "Running", status.Ready, ReadOnlyRoot))
  assert read("", running("false"))
    == Ok(Pod(NotDeleted, "Running", status.Waiting, ReadOnlyRoot))
  assert read("\"deletionTimestamp\":\"2026-12-22T00:00:00Z\"", running("true"))
    == Ok(Pod(Deleting, "Running", status.Ready, ReadOnlyRoot))
  assert read(
      "",
      "\"phase\":\"Running\",\"containerStatuses\":[{\"ready\":false,"
        <> "\"state\":{\"terminated\":{\"exitCode\":137}}}]",
    )
    == Ok(Pod(NotDeleted, "Running", status.Terminated, ReadOnlyRoot))
  // A new pod has no status of its container yet.
  assert read("", "\"phase\":\"Pending\"")
    == Ok(Pod(NotDeleted, "Pending", status.Waiting, ReadOnlyRoot))
  assert status.read_pod("{}") |> result.is_error
  assert status.read_pod("<html>") |> result.is_error
}

pub fn claim_is_read_from_the_answer_test() -> Nil {
  assert status.read_claim("{\"metadata\":{\"name\":\"a\"}}")
    == Ok(Claim(NotDeleted))
  assert status.read_claim("{\"metadata\":{\"deletionTimestamp\":\"now\"}}")
    == Ok(Claim(Deleting))
  assert status.read_claim("[]") |> result.is_error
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
  assert status.read_awake("{}") |> result.is_error
}

pub fn a_pod_tells_what_it_was_made_with_test() -> Nil {
  let security = ",\"securityContext\":{\"readOnlyRootFilesystem\":true}"
  let read = fn(metadata) {
    status.read_made(answer(metadata, security, "\"phase\":\"Pending\""))
  }
  assert read("\"labels\":{\"kumonren.dev/image\":\"data\"}")
    == Ok(Some(domain.Made(Some("data"), None)))
  assert read("") == Ok(Some(domain.Made(None, None)))
  assert read("\"deletionTimestamp\":\"2026-01-01T00:00:00Z\"") == Ok(None)
  assert result.is_error(status.read_made("{}"))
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

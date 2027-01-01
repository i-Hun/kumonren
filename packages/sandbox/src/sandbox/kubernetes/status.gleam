//// Reads the answers of Kubernetes and decides what they mean. Pure.

import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import sandbox/domain.{type Made, type Name, type State, Made}
import sandbox/kubernetes/api.{type Answer, type ExecFailure, type Failure}
import sandbox/kubernetes/manifest
import sandbox/ports.{type DriverError}
import sandbox/words.{
  type Container as Seen, type End, type Instance, type Reason, type Time,
}

/// What matters of a pod. `phase` is the word of Kubernetes.
pub type Pod {
  Pod(deletion: Deletion, phase: String, container: Container, root: Root)
}

/// Whether Kubernetes is on its way to remove an object.
pub type Deletion {
  NotDeleted
  Deleting
}

/// Whether the container may write to its root file system.
pub type Root {
  ReadOnlyRoot
  /// An older launcher made such pods.
  WritableRoot
}

/// What the one container of the pod does. `Waiting` also when it is not listed
/// yet.
pub type Container {
  Ready
  Terminated
  Waiting
}

/// What matters of the claim of a disk.
pub type Claim {
  Claim(deletion: Deletion)
}

/// Decides from both objects. `None` is an object that is not there.
pub fn state(pod: Option(Pod), claim: Option(Claim)) -> State {
  case pod {
    None ->
      case claim {
        None -> domain.Absent
        Some(Claim(deletion: Deleting)) -> domain.Changing
        Some(Claim(deletion: NotDeleted)) -> domain.Stopped
      }
    Some(Pod(deletion: Deleting, ..)) -> domain.Changing
    Some(Pod(deletion: NotDeleted, ..) as pod) ->
      case claim {
        // Its disk is gone, or goes as soon as the pod does: a removal that
        // meets a start leaves that. A stop and a start make both again.
        None | Some(Claim(deletion: Deleting)) -> domain.Broken
        Some(Claim(deletion: NotDeleted)) -> pod_state(pod)
      }
  }
}

fn pod_state(pod: Pod) -> State {
  case pod.root, pod.phase {
    WritableRoot, _ | ReadOnlyRoot, "Succeeded" | ReadOnlyRoot, "Failed" ->
      domain.Broken
    ReadOnlyRoot, "Running" ->
      case pod.container {
        Terminated -> domain.Broken
        Ready -> domain.Running
        Waiting -> domain.Changing
      }
    ReadOnlyRoot, _ -> domain.Changing
  }
}

/// Reads the JSON of a pod.
pub fn read_pod(body: String) -> Result(Pod, json.DecodeError) {
  let decoder = {
    use deletion <- decode.field("metadata", deletion())
    use read_only <- decode.subfield(
      ["spec", "containers"],
      // Kubernetes leaves out what nobody set.
      decode.list(decode.optionally_at(
        ["securityContext", "readOnlyRootFilesystem"],
        False,
        decode.bool,
      )),
    )
    use #(phase, container) <- decode.field("status", {
      use phase <- decode.optional_field("phase", "Unknown", decode.string)
      use containers <- decode.optional_field(
        "containerStatuses",
        [],
        decode.list(container()),
      )
      decode.success(#(phase, containers))
    })
    // The pod has one container, and none is listed before it starts.
    let container = case container {
      [container] -> container
      _ -> Waiting
    }
    let root = case read_only {
      [True] -> ReadOnlyRoot
      _ -> WritableRoot
    }
    decode.success(Pod(deletion:, phase:, container:, root:))
  }
  json.parse(body, decoder)
}

fn container() -> Decoder(Container) {
  use ready <- decode.field("ready", decode.bool)
  use terminated <- decode.optional_field("state", False, {
    use found <- decode.optional_field(
      "terminated",
      False,
      decode.success(True),
    )
    decode.success(found)
  })
  decode.success(case terminated, ready {
    True, _ -> Terminated
    False, True -> Ready
    False, False -> Waiting
  })
}

/// What a pod was made with, from its labels. Nothing for one that is on its
/// way out or dead: the next start makes it anew.
pub fn read_made(body: String) -> Result(Option(Made), json.DecodeError) {
  let label = fn(name, next) {
    decode.optional_field(name, None, decode.optional(decode.string), next)
  }
  let decoder = {
    use made <- decode.field("metadata", {
      use made <- decode.optional_field("labels", Made(None, None), {
        use image <- label(domain.image_label)
        use size <- label(domain.size_label)
        decode.success(Made(image:, size:))
      })
      decode.success(made)
    })
    decode.success(made)
  }
  use pod <- result.try(read_pod(body))
  use made <- result.map(json.parse(body, decoder))
  case pod.deletion, pod_state(pod) == domain.Broken {
    NotDeleted, False -> Some(made)
    NotDeleted, True | Deleting, _ -> None
  }
}

/// The agents of the listed pods, without those that are on their way out.
pub fn read_awake(body: String) -> Result(List(Name), json.DecodeError) {
  let pod = {
    use deletion <- decode.field("metadata", deletion())
    use name <- decode.subfield(
      ["metadata", "labels", manifest.label],
      decode.string,
    )
    decode.success(#(name, deletion))
  }
  use pods <- result.map(json.parse(
    body,
    decode.at(["items"], decode.list(pod)),
  ))
  use #(name, deletion) <- list.filter_map(pods)
  case deletion {
    Deleting -> Error(Nil)
    NotDeleted -> domain.name(name) |> result.replace_error(Nil)
  }
}

/// Reads the JSON of a claim.
pub fn read_claim(body: String) -> Result(Claim, json.DecodeError) {
  let decoder = {
    use deletion <- decode.field("metadata", deletion())
    decode.success(Claim(deletion:))
  }
  json.parse(body, decoder)
}

fn deletion() -> Decoder(Deletion) {
  use time <- decode.optional_field(
    "deletionTimestamp",
    None,
    decode.optional(decode.string),
  )
  decode.success(case time {
    Some(_) -> Deleting
    None -> NotDeleted
  })
}

/// The meaning of an answer that is not the wanted one. A quota that is used up
/// is a 403 too, so the text of Kubernetes is kept.
pub fn refusal(answer: Answer) -> DriverError {
  let message =
    json.parse(answer.body, decode.at(["message"], decode.string))
    |> result.unwrap("no reason given")
  let detail = "Kubernetes " <> int.to_string(answer.status) <> ": " <> message
  case answer.status {
    429 -> ports.Unavailable(detail)
    status if status >= 500 -> ports.Unavailable(detail)
    _ -> ports.Refused(detail)
  }
}

/// A call without an answer may be repeated. One without a token was never
/// sent.
pub fn failure(failure: Failure) -> DriverError {
  case failure {
    api.NoAnswer(detail:) -> ports.Unavailable("Kubernetes: " <> detail)
    api.NoToken ->
      ports.Refused("Kubernetes: cannot read the token of the service account")
  }
}

/// A pod that is not there means that the command did not run.
pub fn command_failure(problem: ExecFailure) -> DriverError {
  case problem {
    api.NotConnected(reason) -> failure(reason)
    api.NotUpgraded(answer) ->
      case answer.status {
        404 -> ports.NotRunning
        _ -> refusal(answer)
      }
    api.Lost -> ports.Unavailable("the command ended without a result")
  }
}

/// How the pod and its one container run or ended, and the uid that tells it
/// from the pods before and after it. The messages of Kubernetes are never read:
/// they can hold what a program printed.
pub fn read_instance(
  body: String,
) -> Result(#(String, Instance), json.DecodeError) {
  let decoder = {
    use uid <- decode.then(decode.optionally_at(
      ["metadata", "uid"],
      "",
      decode.string,
    ))
    use status <- decode.field("status", {
      use phase <- decode.optional_field("phase", "Unknown", decode.string)
      use reason <- word("reason")
      use containers <- decode.optional_field(
        "containerStatuses",
        [],
        decode.list(running()),
      )
      // The pod has one container: of none or of several nothing is known.
      let #(restarts, container, last_end) = case containers {
        [one] -> one
        _ -> #(None, words.Unreported, None)
      }
      decode.success(words.Instance(
        phase: words.phase(phase),
        reason:,
        restarts:,
        container:,
        last_end:,
      ))
    })
    decode.success(#(uid, status))
  }
  json.parse(body, decoder)
}

fn word(name: String, next: fn(Option(Reason)) -> Decoder(a)) -> Decoder(a) {
  decode.optional_field(
    name,
    None,
    decode.map(decode.string, fn(word) { Some(words.reason(word)) }),
    next,
  )
}

fn time(name: String, next: fn(Option(Time)) -> Decoder(a)) -> Decoder(a) {
  let said =
    decode.optional(decode.string)
    |> decode.map(option.then(_, words.time))
  decode.optional_field(name, None, said, next)
}

fn number(name: String, next: fn(Option(Int)) -> Decoder(a)) -> Decoder(a) {
  decode.optional_field(name, None, decode.map(decode.int, Some), next)
}

fn running() -> Decoder(#(Option(Int), Seen, Option(End))) {
  use restarts <- number("restartCount")
  use container <- decode.optional_field("state", words.Unreported, state_of())
  use last <- decode.optional_field("lastState", words.Unreported, state_of())
  let last_end = case last {
    words.Ended(end) -> Some(end)
    words.Unreported | words.Waiting(_) | words.Alive(_) -> None
  }
  decode.success(#(restarts, container, last_end))
}

/// Kubernetes sets one of the three.
fn state_of() -> Decoder(Seen) {
  let waiting = {
    use reason <- word("reason")
    decode.success(Some(words.Waiting(reason)))
  }
  let alive = {
    use started <- time("startedAt")
    decode.success(Some(words.Alive(started)))
  }
  let ended = {
    use reason <- word("reason")
    use exit_code <- number("exitCode")
    use signal <- number("signal")
    use finished_at <- time("finishedAt")
    decode.success(
      Some(words.Ended(words.End(reason:, exit_code:, signal:, finished_at:))),
    )
  }
  use waiting <- decode.optional_field("waiting", None, waiting)
  use alive <- decode.optional_field("running", None, alive)
  use ended <- decode.optional_field("terminated", None, ended)
  decode.success(case ended, alive, waiting {
    Some(found), _, _ -> found
    None, Some(found), _ -> found
    None, None, Some(found) -> found
    None, None, None -> words.Unreported
  })
}

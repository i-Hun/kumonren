//// Reads the answers of Kubernetes and decides what they mean. Pure.

import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import sandbox/catalog.{type Made, Made}
import sandbox/domain.{type Name, type State}
import sandbox/kubernetes/api.{type Answer, type ExecFailure, type Failure}
import sandbox/kubernetes/manifest
import sandbox/ports.{type DriverError}

pub type Pod {
  Pod(
    deleting: Bool,
    phase: String,
    container: Container,
    /// Whether its root is read-only. An older launcher made pods without it.
    read_only: Bool,
  )
}

pub type Container {
  Ready
  Terminated
  Waiting
}

pub type Claim {
  Claim(deleting: Bool)
}

pub fn state(pod: Option(Pod), claim: Option(Claim)) -> State {
  case pod {
    None ->
      case claim {
        None -> domain.Absent
        Some(Claim(deleting: True)) -> domain.Changing
        Some(Claim(deleting: False)) -> domain.Stopped
      }
    Some(Pod(deleting: True, ..)) -> domain.Changing
    Some(Pod(deleting: False, ..) as pod) ->
      case claim {
        // Its disk is gone, or goes as soon as the pod does: a removal that
        // meets a start leaves that. A stop and a start make both again.
        None | Some(Claim(deleting: True)) -> domain.Broken
        Some(Claim(deleting: False)) -> pod_state(pod)
      }
  }
}

fn pod_state(pod: Pod) -> State {
  case pod.read_only, pod.phase {
    False, _ | True, "Succeeded" | True, "Failed" -> domain.Broken
    True, "Running" ->
      case pod.container {
        Terminated -> domain.Broken
        Ready -> domain.Running
        Waiting -> domain.Changing
      }
    True, _ -> domain.Changing
  }
}

pub fn read_pod(body: String) -> Result(Pod, Nil) {
  let decoder = {
    use deleting <- decode.field("metadata", deleting())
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
    let read_only = read_only == [True]
    decode.success(Pod(deleting:, phase:, container:, read_only:))
  }
  json.parse(body, decoder) |> result.replace_error(Nil)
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
pub fn read_made(body: String) -> Result(Option(Made), Nil) {
  let label = fn(name, next) {
    decode.optional_field(name, None, decode.optional(decode.string), next)
  }
  let decoder = {
    use made <- decode.field("metadata", {
      use made <- decode.optional_field("labels", Made(None, None), {
        use image <- label(catalog.image_label)
        use size <- label(catalog.size_label)
        decode.success(Made(image:, size:))
      })
      decode.success(made)
    })
    decode.success(made)
  }
  use pod <- result.try(read_pod(body))
  use made <- result.map(json.parse(body, decoder) |> result.replace_error(Nil))
  case pod.deleting || pod_state(pod) == domain.Broken {
    True -> None
    False -> Some(made)
  }
}

/// The agents of the listed pods, without those that are on their way out.
pub fn read_awake(body: String) -> Result(List(Name), Nil) {
  let pod = {
    use deleting <- decode.field("metadata", deleting())
    use name <- decode.subfield(
      ["metadata", "labels", manifest.label],
      decode.string,
    )
    decode.success(#(name, deleting))
  }
  use pods <- result.map(
    json.parse(body, decode.at(["items"], decode.list(pod)))
    |> result.replace_error(Nil),
  )
  use #(name, deleting) <- list.filter_map(pods)
  case deleting {
    True -> Error(Nil)
    False -> domain.name(name)
  }
}

pub fn read_claim(body: String) -> Result(Claim, Nil) {
  let decoder = {
    use deleting <- decode.field("metadata", deleting())
    decode.success(Claim(deleting:))
  }
  json.parse(body, decoder) |> result.replace_error(Nil)
}

fn deleting() -> Decoder(Bool) {
  use time <- decode.optional_field(
    "deletionTimestamp",
    None,
    decode.optional(decode.string),
  )
  decode.success(option.is_some(time))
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

pub fn failure(failure: Failure) -> DriverError {
  case failure {
    api.NoAnswer(detail:) -> ports.Unavailable("Kubernetes: " <> detail)
    api.NoToken ->
      ports.Refused("Kubernetes: cannot read the token of the service account")
  }
}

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

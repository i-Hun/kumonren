//// Reads the answers of Docker and decides what they mean. Pure.

import gleam/dict
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import sandbox/docker/api.{type Answer, type ExecFailure, type Failure}
import sandbox/docker/manifest.{type Place, Place}
import sandbox/domain.{type Made, type Name, type State, Made}
import sandbox/ports.{type DriverError}
import sandbox/words.{type Instance}

/// What matters of a container.
pub type Container {
  Container(
    id: String,
    status: Status,
    exit_code: Int,
    memory: Memory,
    started_at: String,
    finished_at: String,
    made: Made,
  )
}

pub type Status {
  /// It was made and never started.
  Created
  Alive
  /// Docker is on its way to remove it.
  Leaving
  Over
}

/// Whether the kernel ended the container for its use of memory.
pub type Memory {
  Enough
  Exhausted
}

/// What matters of the network of a sandbox.
pub type Network {
  Network(place: Place, members: List(String))
}

/// `disk` tells whether there is a volume with the files.
pub fn state(container: Option(Container), disk disk: Bool) -> State {
  case container {
    Some(Container(status: Alive, ..)) -> domain.Running
    Some(Container(status: Leaving, ..)) -> domain.Changing
    Some(Container(status: Over, ..)) -> domain.Broken
    // The start makes what is missing, and starts a container that is there.
    Some(Container(status: Created, ..)) -> domain.Stopped
    None if disk -> domain.Stopped
    None -> domain.Absent
  }
}

/// Reads the answer about one container.
pub fn read_container(body: String) -> Result(Container, json.DecodeError) {
  let decoder = {
    use id <- decode.field("Id", decode.string)
    use labels <- decode.subfield(["Config", "Labels"], labels())
    use container <- decode.field("State", {
      use status <- decode.field("Status", decode.string)
      use exit_code <- decode.field("ExitCode", decode.int)
      use exhausted <- decode.field("OOMKilled", decode.bool)
      use started_at <- decode.field("StartedAt", decode.string)
      use finished_at <- decode.field("FinishedAt", decode.string)
      let memory = case exhausted {
        True -> Exhausted
        False -> Enough
      }
      decode.success(Container(
        id:,
        status: status_of(status),
        exit_code:,
        memory:,
        started_at:,
        finished_at:,
        made: Made(
          image: dict.get(labels, domain.image_label) |> option.from_result,
          size: dict.get(labels, domain.size_label) |> option.from_result,
        ),
      ))
    })
    decode.success(container)
  }
  json.parse(body, decoder)
}

fn labels() -> Decoder(dict.Dict(String, String)) {
  decode.optional(decode.dict(decode.string, decode.string))
  |> decode.map(option.unwrap(_, dict.new()))
}

fn status_of(word: String) -> Status {
  case word {
    "created" -> Created
    "running" -> Alive
    "removing" -> Leaving
    // Ended, or stopped halfway: a new container takes its place.
    _ -> Over
  }
}

/// What the next start keeps: nothing of a container that is over.
pub fn made(container: Option(Container)) -> Option(Made) {
  case container {
    Some(Container(status: Alive, made:, ..)) -> Some(made)
    Some(Container(..)) | None -> None
  }
}

/// How the container runs or ended, in the words that Kubernetes has for it.
pub fn instance(container: Container) -> Instance {
  let time = fn(text) {
    // Without the parts of a second, which nobody is told.
    case string.split_once(text, ".") {
      Ok(#(whole, _)) -> words.time(whole <> "Z")
      Error(Nil) -> words.time(text)
    }
  }
  let #(phase, seen) = case container.status {
    Created -> #("Pending", words.Waiting(None))
    Alive -> #("Running", words.Alive(time(container.started_at)))
    Leaving | Over -> {
      let reason = case container.memory, container.exit_code {
        Exhausted, _ -> "OOMKilled"
        Enough, 0 -> "Completed"
        Enough, _ -> "Error"
      }
      let phase = case container.exit_code {
        0 -> "Succeeded"
        _ -> "Failed"
      }
      let end =
        words.End(
          reason: Some(words.reason(reason)),
          exit_code: Some(container.exit_code),
          signal: None,
          finished_at: time(container.finished_at),
        )
      #(phase, words.Ended(end))
    }
  }
  words.Instance(
    phase: words.phase(phase),
    reason: None,
    restarts: None,
    container: seen,
    last_end: None,
  )
}

/// A sandbox of a list: its name, its status and its addresses.
pub type Listed {
  Listed(name: Name, status: Status, addresses: List(String))
}

/// The containers of a list that are sandboxes.
pub fn read_list(body: String) -> Result(List(Listed), json.DecodeError) {
  let one = {
    use name <- decode.subfield(
      ["Labels", manifest.sandbox_label],
      decode.string,
    )
    use status <- decode.field("State", decode.string)
    use networks <- decode.subfield(
      ["NetworkSettings", "Networks"],
      decode.dict(decode.string, decode.at(["IPAddress"], decode.string)),
    )
    // One that does not run has an empty text there.
    let addresses = dict.values(networks) |> list.filter(fn(ip) { ip != "" })
    decode.success(#(name, status_of(status), addresses))
  }
  use all <- result.map(json.parse(body, decode.list(one)))
  use #(name, status, addresses) <- list.filter_map(all)
  domain.name(name)
  |> result.map(Listed(_, status, addresses))
}

/// Reads the volume of a sandbox: the one that has the files.
pub fn read_disk(body: String) -> Result(String, json.DecodeError) {
  let decoder = {
    use name <- decode.field("Name", decode.string)
    use labels <- decode.field("Labels", labels())
    decode.success(dict.get(labels, manifest.disk_label) |> result.unwrap(name))
  }
  json.parse(body, decoder)
}

/// Reads the network of a sandbox with the names of its containers.
pub fn read_network(body: String) -> Result(Network, json.DecodeError) {
  let decoder = {
    use place <- decode.subfield(
      ["Labels", manifest.place_label],
      decode.string,
    )
    use members <- decode.optional_field(
      "Containers",
      [],
      decode.dict(decode.string, decode.at(["Name"], decode.string))
        |> decode.map(dict.values),
    )
    case int.parse(place) {
      Ok(number) -> decode.success(Network(Place(number), members))
      Error(Nil) -> decode.failure(Network(Place(0), []), "place")
    }
  }
  json.parse(body, decoder)
}

/// The meaning of an answer that is not the wanted one.
pub fn refusal(answer: Answer) -> DriverError {
  let detail =
    "Docker " <> int.to_string(answer.status) <> ": " <> api.message(answer)
  case answer.status {
    status if status >= 500 -> ports.Unavailable(detail)
    _ -> ports.Refused(detail)
  }
}

pub fn failure(failure: Failure) -> DriverError {
  case failure {
    api.NotAsked(detail:) | api.NoAnswer(detail:) ->
      ports.Unavailable("Docker: " <> detail)
  }
}

/// A container that is not there or does not run took no command.
pub fn command_failure(problem: ExecFailure) -> DriverError {
  case problem {
    api.NotReached(reason) -> failure(reason)
    api.NotStarted(answer) ->
      case answer.status {
        404 | 409 -> ports.NotRunning
        _ -> refusal(answer)
      }
    api.Lost -> ports.Unavailable("the command ended without a result")
  }
}

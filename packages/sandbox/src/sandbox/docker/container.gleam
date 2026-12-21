//// What we say to the Docker Engine API and how we read its answers. Pure.

import gleam/bit_array
import gleam/crypto
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json.{type Json}
import gleam/option.{type Option, None}
import gleam/string
import sandbox/domain.{type Limits, type Name, type Specification}

/// Set by the operator. A caller of the launcher can choose none of it.
pub type Settings {
  Settings(image: String, network: String, limits: Limits)
}

pub type Found {
  Found(running: Bool, health: Option(String), fingerprint: Option(String))
}

const fingerprint_label = "kumoren.fingerprint"

const user = "10001"

/// Memory that `/tmp` may take, a part of the limit of the sandbox.
const temporary_mb = 256

pub fn name(name: Name) -> String {
  "kumoren-sandbox-" <> domain.value(name)
}

pub fn disk(name: Name) -> String {
  "kumoren-work-" <> domain.value(name)
}

/// Changes whenever the container would be created differently, for example
/// after an update of the image.
pub fn fingerprint(settings: Settings, specification: Specification) -> String {
  create(settings, specification, [])
  |> json.to_string
  |> bit_array.from_string
  |> crypto.hash(crypto.Sha256, _)
  |> bit_array.base16_encode
  |> string.lowercase
}

pub fn creation(settings: Settings, specification: Specification) -> Json {
  create(settings, specification, [
    #(fingerprint_label, json.string(fingerprint(settings, specification))),
  ])
}

fn create(
  settings: Settings,
  specification: Specification,
  labels: List(#(String, Json)),
) -> Json {
  let Settings(image:, network:, limits:) = settings
  let memory = limits.memory_mb * 1_048_576
  json.object([
    #("Image", json.string(image)),
    #("User", json.string(user <> ":" <> user)),
    #("Env", json.array(["SANDBOX_TOKEN=" <> specification.token], json.string)),
    #("Labels", json.object(labels)),
    #(
      "HostConfig",
      json.object([
        #("NetworkMode", json.string(network)),
        #("ReadonlyRootfs", json.bool(True)),
        #("Privileged", json.bool(False)),
        #("CapDrop", json.array(["ALL"], json.string)),
        #("SecurityOpt", json.array(["no-new-privileges:true"], json.string)),
        #("Memory", json.int(memory)),
        // The same number means no swap.
        #("MemorySwap", json.int(memory)),
        #("NanoCpus", json.int(limits.cpus * 1_000_000_000)),
        #("PidsLimit", json.int(limits.processes)),
        #("Init", json.bool(True)),
        #("RestartPolicy", json.object([#("Name", json.string("no"))])),
        #("Tmpfs", json.object(temporary(specification))),
        #("Mounts", json.preprocessed_array(disks(specification))),
      ]),
    ),
  ])
}

fn temporary(specification: Specification) -> List(#(String, Json)) {
  let options =
    json.string(
      "rw,nosuid,nodev,mode=1777,size=" <> int.to_string(temporary_mb) <> "m",
    )
  case specification.keeps_work {
    True -> [#("/tmp", options)]
    False -> [#("/tmp", options), #("/work", options)]
  }
}

fn disks(specification: Specification) -> List(Json) {
  case specification.keeps_work {
    False -> []
    True -> [
      json.object([
        #("Type", json.string("volume")),
        #("Source", json.string(disk(specification.name))),
        #("Target", json.string("/work")),
      ]),
    ]
  }
}

pub fn found() -> Decoder(Found) {
  use running <- decode.subfield(["State", "Running"], decode.bool)
  use health <- decode.then(optionally(["State", "Health", "Status"]))
  use fingerprint <- decode.then(
    optionally(["Config", "Labels", fingerprint_label]),
  )
  decode.success(Found(running:, health:, fingerprint:))
}

fn optionally(path: List(String)) -> Decoder(Option(String)) {
  decode.optionally_at(path, None, decode.optional(decode.string))
}

pub fn state(found: Found) -> domain.State {
  case found.running, found.health {
    True, option.Some("healthy") -> domain.Running
    True, _ -> domain.Starting
    False, _ -> domain.Absent
  }
}

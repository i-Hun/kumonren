//// The three objects of a sandbox: a container, the volume of its files and a
//// network for itself alone. Pure.

import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import sandbox/domain.{type Asked, type Name}
import sandbox/script

/// What all sandboxes of the installation have in common.
pub type Settings {
  Settings(
    /// Tells the sandboxes of this installation from others on the computer.
    installation: String,
    image: String,
    memory_mb: Int,
    cpus: Int,
    /// The container of the proxy and its port.
    gate: String,
    gate_port: Int,
    /// A runtime that Docker knows by this name, such as `runsc`.
    runtime: Option(String),
  )
}

/// Their values are the installation and the name of the agent.
pub const installation_label = "kumonren.dev/installation"

pub const sandbox_label = "kumonren.dev/sandbox"

/// Names the volume of an older release that has the files of the sandbox.
pub const disk_label = "kumonren.dev/disk"

/// The number of the place of a network.
pub const place_label = "kumonren.dev/place"

/// The user `agent` of `deploy/sandbox.Dockerfile`.
pub const user = "10001:10001"

/// Bash is the first process of the container, so it collects ended programs
/// that a command left behind. It goes on when a command ends its `sleep`.
const main_process = [
  "bash", "-c", "trap 'exit 0' TERM; while :; do sleep infinity & wait; done",
]

const processes = 512

/// The container, its volume and its network have the same name.
pub fn object_name(settings: Settings, name: Name) -> String {
  settings.installation <> "-sandbox-" <> domain.value(name)
}

fn labels(
  settings: Settings,
  name: Name,
  more: List(#(String, String)),
) -> #(String, Json) {
  let own = [
    #(installation_label, settings.installation),
    #(sandbox_label, domain.value(name)),
  ]
  let labels =
    list.append(own, more)
    |> list.map(fn(label) { #(label.0, json.string(label.1)) })
  #("Labels", json.object(labels))
}

/// The disk of a sandbox. `disk` is the volume that really has the files, when
/// that is another one.
pub fn volume(settings: Settings, name: Name, disk: Option(String)) -> Json {
  let more = case disk {
    Some(disk) -> [#(disk_label, disk)]
    None -> []
  }
  json.object([
    #("Name", json.string(object_name(settings, name))),
    labels(settings, name, more),
  ])
}

/// A part of the private addresses for sandboxes. The bridge of an isolated
/// network has no address, so this computer gets no route for them, and a
/// company network that has the same addresses stays reachable.
pub type Place {
  Place(number: Int)
}

/// How many networks of eight addresses are in `10.213.0.0/16`.
pub const places = 8192

fn address(place: Place, host: Int) -> String {
  let first = place.number * 8
  "10.213."
  <> int.to_string(first / 256)
  <> "."
  <> int.to_string(first % 256 + host)
}

pub fn subnet(place: Place) -> String {
  address(place, 0) <> "/29"
}

pub fn gate_address(place: Place) -> String {
  address(place, 2)
}

pub fn sandbox_address(place: Place) -> String {
  address(place, 3)
}

/// `Internal` takes the way out. `isolated` leaves the bridge without an address:
/// with one a sandbox would reach every program that listens on this computer.
pub fn network(settings: Settings, name: Name, place: Place) -> Json {
  let range = json.object([#("Subnet", json.string(subnet(place)))])
  json.object([
    #("Name", json.string(object_name(settings, name))),
    #("Driver", json.string("bridge")),
    #("Internal", json.bool(True)),
    #("EnableIPv6", json.bool(False)),
    #(
      "Options",
      json.object([
        #(
          "com.docker.network.bridge.gateway_mode_ipv4",
          json.string("isolated"),
        ),
      ]),
    ),
    #("IPAM", json.object([#("Config", json.preprocessed_array([range]))])),
    labels(settings, name, [#(place_label, int.to_string(place.number))]),
  ])
}

/// What connects the proxy with the network of a sandbox.
pub fn gate(settings: Settings, place: Place) -> Json {
  json.object([
    #("Container", json.string(settings.gate)),
    #("EndpointConfig", endpoint(gate_address(place))),
  ])
}

fn endpoint(address: String) -> Json {
  json.object([
    #("IPAMConfig", json.object([#("IPv4Address", json.string(address))])),
  ])
}

/// The image that the sandbox is asked to have.
pub fn image(settings: Settings, asked: Asked) -> String {
  option.map(asked.image, fn(image) { image.reference })
  |> option.unwrap(settings.image)
}

/// It runs as a user without rights, sees nothing of this computer and never
/// restarts by itself. The names that were asked for stay in its labels.
pub fn container(
  settings: Settings,
  name: Name,
  asked: Asked,
  disk: String,
  place: Place,
) -> Json {
  let #(cpus, memory_mb) = case asked.size {
    Some(size) -> #(size.cpus, size.memory_mb)
    None -> #(settings.cpus, settings.memory_mb)
  }
  let offers =
    option.values([
      option.map(asked.image, fn(image) { #(domain.image_label, image.name) }),
      option.map(asked.size, fn(size) { #(domain.size_label, size.name) }),
    ])
  let memory = json.int(memory_mb * 1_048_576)
  let object = object_name(settings, name)
  let network = #(object, endpoint(sandbox_address(place)))
  let runtime =
    option.map(settings.runtime, fn(name) { #("Runtime", json.string(name)) })
  json.object([
    #("Image", json.string(image(settings, asked))),
    #("User", json.string(user)),
    #("WorkingDir", json.string("/sandbox")),
    #("Entrypoint", json.array(main_process, json.string)),
    #(
      "Env",
      json.array(
        script.proxy_variables(
          gate_address(place) <> ":" <> int.to_string(settings.gate_port),
        ),
        json.string,
      ),
    ),
    labels(settings, name, offers),
    #(
      "NetworkingConfig",
      json.object([#("EndpointsConfig", json.object([network]))]),
    ),
    #(
      "HostConfig",
      json.object(
        list.append(option.values([runtime]), [
          #("NetworkMode", json.string(object)),
          #("ReadonlyRootfs", json.bool(True)),
          #("CapDrop", json.array(["ALL"], json.string)),
          #("SecurityOpt", json.array(["no-new-privileges:true"], json.string)),
          #("PidsLimit", json.int(processes)),
          #("Memory", memory),
          // The same number: no swap on top of it.
          #("MemorySwap", memory),
          #("NanoCpus", json.int(cpus * 1_000_000_000)),
          #("RestartPolicy", json.object([#("Name", json.string("no"))])),
          // A program of the agent may write to the output of the first process
          // and would fill the disk of this computer with it.
          #("LogConfig", json.object([#("Type", json.string("none"))])),
          #(
            "Mounts",
            json.preprocessed_array([
              json.object([
                #("Type", json.string("volume")),
                #("Source", json.string(disk)),
                #("Target", json.string("/sandbox")),
              ]),
              // A volume without a name goes with the container. In memory it
              // would count towards the limit above.
              json.object([
                #("Type", json.string("volume")),
                #("Target", json.string("/tmp")),
              ]),
            ]),
          ),
        ]),
      ),
    ),
  ])
}

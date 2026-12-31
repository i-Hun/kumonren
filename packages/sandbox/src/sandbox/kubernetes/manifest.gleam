//// The two objects of a sandbox: a pod and the claim of its disk. Pure.

import gleam/dict.{type Dict}
import gleam/dynamic/decode
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import sandbox/domain.{type Asked, type Name}

/// What an operator says about nodes, images and the runtime. `pull` is the pull
/// policy of the image. Without `runtime` the cluster takes its default one.
pub type Placement {
  Placement(
    selector: Dict(String, String),
    tolerations: List(Dict(String, String)),
    secrets: List(String),
    pull: String,
    runtime: Option(String),
  )
}

/// Any node, the runtime of the cluster and an image that needs no secret.
pub fn defaults() -> Placement {
  Placement(dict.new(), [], [], "IfNotPresent", None)
}

/// Why a text is no placement.
pub type InvalidPlacement {
  UnreadablePlacement(json.DecodeError)
  UnknownPullPolicy(policy: String)
  InvalidRuntimeClass(name: String)
}

/// Reads JSON with the field names of a pod. All have to be there but
/// `runtimeClassName`, which may also be empty.
pub fn placement(text: String) -> Result(Placement, InvalidPlacement) {
  let strings = decode.dict(decode.string, decode.string)
  let decoder = {
    use selector <- decode.field("nodeSelector", strings)
    use tolerations <- decode.field("tolerations", decode.list(strings))
    use secrets <- decode.field(
      "imagePullSecrets",
      decode.list(decode.at(["name"], decode.string)),
    )
    use pull <- decode.field("imagePullPolicy", decode.string)
    use runtime <- decode.optional_field("runtimeClassName", "", decode.string)
    let runtime = case runtime {
      "" -> None
      name -> Some(name)
    }
    decode.success(Placement(selector, tolerations, secrets, pull, runtime))
  }
  use settings <- result.try(
    json.parse(text, decoder) |> result.map_error(UnreadablePlacement),
  )
  use _ <- result.try(case settings.runtime {
    Some(name) -> class_name(name)
    None -> Ok(Nil)
  })
  case settings.pull {
    "Always" | "IfNotPresent" | "Never" -> Ok(settings)
    policy -> Error(UnknownPullPolicy(policy:))
  }
}

/// The name of an object of the cluster.
fn class_name(name: String) -> Result(Nil, InvalidPlacement) {
  let edge = "abcdefghijklmnopqrstuvwxyz0123456789"
  let inner = edge <> "-."
  let characters = string.to_graphemes(name)
  let at_edge = fn(found) {
    result.is_ok(found) && string.contains(edge, result.unwrap(found, ""))
  }
  case
    list.length(characters) <= 253
    && list.all(characters, string.contains(inner, _))
    && at_edge(list.first(characters))
    && at_edge(list.last(characters))
  {
    True -> Ok(Nil)
    False -> Error(InvalidRuntimeClass(name))
  }
}

fn labels(values: Dict(String, String)) -> Json {
  json.dict(values, fn(key) { key }, json.string)
}

/// What all sandboxes of the installation have in common.
pub type Settings {
  Settings(
    placement: Placement,
    image: String,
    memory_mb: Int,
    cpus: Int,
    disk_gb: Int,
    /// Without one the cluster takes its default class.
    storage_class: Option(String),
  )
}

/// The one container of the pod.
pub const container = "sandbox"

/// The user `agent` of `deploy/sandbox.Dockerfile`.
const user = 10_001

/// Bash is the first process of the container, so it collects ended programs
/// that a command left behind. Without the trap the kernel would ignore TERM
/// for it, and every stop would wait for the kill.
const main_process = ["bash", "-c", "trap 'exit 0' TERM; sleep infinity & wait"]

/// The kubelet mounts a file of the node here that anyone may write, and counts
/// it towards no limit. At its usual place in `/dev` an agent could fill the
/// disk of the node. Only root may enter `/root`.
const termination_message = "/root/termination-log"

/// Its value is the name of the agent.
pub const label = "kumonren.dev/sandbox"

/// The pod and its claim have the same name.
pub fn object_name(name: Name) -> String {
  "sandbox-" <> domain.value(name)
}

/// It runs as a user without rights, has no token of the cluster and never
/// restarts by itself. The names that were asked for stay in its labels.
pub fn pod(settings: Settings, name: Name, asked: Asked) -> Json {
  let offers =
    option.values([
      option.map(asked.image, fn(image) { #(domain.image_label, image.name) }),
      option.map(asked.size, fn(size) { #(domain.size_label, size.name) }),
    ])
  let settings = case asked.image {
    Some(image) -> Settings(..settings, image: image.reference)
    None -> settings
  }
  let settings = case asked.size {
    Some(size) ->
      Settings(..settings, cpus: size.cpus, memory_mb: size.memory_mb)
    None -> settings
  }
  let runtime =
    option.map(settings.placement.runtime, fn(name) {
      #("runtimeClassName", json.string(name))
    })
  [
    #("nodeSelector", labels(settings.placement.selector)),
    #("tolerations", json.array(settings.placement.tolerations, labels)),
    #(
      "imagePullSecrets",
      json.array(settings.placement.secrets, fn(name) {
        json.object([#("name", json.string(name))])
      }),
    ),
    #("restartPolicy", json.string("Never")),
    #("terminationGracePeriodSeconds", json.int(1)),
    #("automountServiceAccountToken", json.bool(False)),
    #("enableServiceLinks", json.bool(False)),
    #(
      "securityContext",
      json.object([
        #("runAsNonRoot", json.bool(True)),
        #("runAsUser", json.int(user)),
        #("runAsGroup", json.int(user)),
        #("fsGroup", json.int(user)),
        // Or every start would walk through all files of the agent.
        #("fsGroupChangePolicy", json.string("OnRootMismatch")),
        #(
          "seccompProfile",
          json.object([#("type", json.string("RuntimeDefault"))]),
        ),
      ]),
    ),
    #("containers", json.preprocessed_array([main_container(settings)])),
    #(
      "volumes",
      json.preprocessed_array([
        json.object([
          #("name", json.string("files")),
          #(
            "persistentVolumeClaim",
            json.object([#("claimName", json.string(object_name(name)))]),
          ),
        ]),
        // It counts towards the limit of `ephemeral-storage`.
        json.object([
          #("name", json.string("temporary")),
          #("emptyDir", json.object([])),
        ]),
      ]),
    ),
  ]
  |> list.append(option.values([runtime]), _)
  |> object("Pod", name, offers, _)
}

fn main_container(settings: Settings) -> Json {
  let memory = json.string(int.to_string(settings.memory_mb) <> "Mi")
  json.object([
    #("name", json.string(container)),
    #("image", json.string(settings.image)),
    #("imagePullPolicy", json.string(settings.placement.pull)),
    #("command", json.array(main_process, json.string)),
    #("terminationMessagePath", json.string(termination_message)),
    #(
      "securityContext",
      json.object([
        #("readOnlyRootFilesystem", json.bool(True)),
        #("allowPrivilegeEscalation", json.bool(False)),
        #(
          "capabilities",
          json.object([#("drop", json.array(["ALL"], json.string))]),
        ),
      ]),
    ),
    #(
      "resources",
      json.object([
        #(
          "limits",
          json.object([
            #("cpu", json.string(int.to_string(settings.cpus))),
            #("memory", memory),
            #("ephemeral-storage", json.string("2Gi")),
          ]),
        ),
        // Idle sandboxes can share a processor, but not memory: a node that
        // runs out of it kills some of them.
        #(
          "requests",
          json.object([#("cpu", json.string("100m")), #("memory", memory)]),
        ),
      ]),
    ),
    #(
      "volumeMounts",
      json.preprocessed_array([
        json.object([
          #("name", json.string("files")),
          #("mountPath", json.string("/sandbox")),
        ]),
        json.object([
          #("name", json.string("temporary")),
          #("mountPath", json.string("/tmp")),
        ]),
      ]),
    ),
  ])
}

/// The disk outlives the pod: only `remove` deletes it.
pub fn claim(settings: Settings, name: Name) -> Json {
  let size = json.string(int.to_string(settings.disk_gb) <> "Gi")
  let class = case settings.storage_class {
    Some(class) -> [#("storageClassName", json.string(class))]
    None -> []
  }
  object("PersistentVolumeClaim", name, [], [
    #("accessModes", json.array(["ReadWriteOnce"], json.string)),
    #(
      "resources",
      json.object([#("requests", json.object([#("storage", size)]))]),
    ),
    ..class
  ])
}

fn object(
  kind: String,
  name: Name,
  more: List(#(String, String)),
  specification: List(#(String, Json)),
) -> Json {
  // The NetworkPolicy of the chart selects sandboxes by this label.
  let labels =
    list.map([#(label, domain.value(name)), ..more], fn(entry) {
      #(entry.0, json.string(entry.1))
    })
  json.object([
    #("apiVersion", json.string("v1")),
    #("kind", json.string(kind)),
    #(
      "metadata",
      json.object([
        #("name", json.string(object_name(name))),
        #("labels", json.object(labels)),
      ]),
    ),
    #("spec", json.object(specification)),
  ])
}

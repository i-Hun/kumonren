//// The two objects of a sandbox: a pod and the claim of its disk. Pure.

import gleam/int
import gleam/json.{type Json}
import gleam/option.{type Option, None, Some}
import sandbox/domain.{type Name}

pub type Settings {
  Settings(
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

/// The pod and its claim have the same name.
pub fn object_name(name: Name) -> String {
  "sandbox-" <> domain.value(name)
}

pub fn pod(settings: Settings, name: Name) -> Json {
  object("Pod", name, [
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
      ]),
    ),
  ])
}

fn main_container(settings: Settings) -> Json {
  let memory = json.string(int.to_string(settings.memory_mb) <> "Mi")
  json.object([
    #("name", json.string(container)),
    #("image", json.string(settings.image)),
    #("imagePullPolicy", json.string("IfNotPresent")),
    #("command", json.array(main_process, json.string)),
    #(
      "securityContext",
      json.object([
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
      ]),
    ),
  ])
}

pub fn claim(settings: Settings, name: Name) -> Json {
  let size = json.string(int.to_string(settings.disk_gb) <> "Gi")
  let class = case settings.storage_class {
    Some(class) -> [#("storageClassName", json.string(class))]
    None -> []
  }
  object("PersistentVolumeClaim", name, [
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
  specification: List(#(String, Json)),
) -> Json {
  // The NetworkPolicy of the chart selects sandboxes by this label.
  let labels = [#("kumoren.dev/sandbox", json.string(domain.value(name)))]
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

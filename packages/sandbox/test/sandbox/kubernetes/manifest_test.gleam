//// Looks at the facts that keep a sandbox closed, not at the whole text.

import gleam/dict
import gleam/dynamic/decode.{type Decoder}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import sandbox/domain
import sandbox/kubernetes/manifest.{Settings}

fn settings() -> manifest.Settings {
  Settings(
    placement: manifest.defaults(),
    image: "sandbox:1",
    memory_mb: 1024,
    cpus: 2,
    disk_gb: 3,
    storage_class: None,
  )
}

fn name() -> domain.Name {
  let assert Ok(name) = domain.name("a-1")
  name
}

fn look(object: Json, path: List(String), decoder: Decoder(a)) -> a {
  let assert Ok(value) =
    json.parse(json.to_string(object), decode.at(path, decoder))
  value
}

fn pod(path: List(String), decoder: Decoder(a)) -> a {
  look(
    manifest.pod(settings(), name(), domain.Asked(None, None)),
    path,
    decoder,
  )
}

/// The pod has one container; the decoder looks inside it.
fn container(path: List(String), decoder: Decoder(a)) -> a {
  let assert [value] =
    pod(["spec", "containers"], decode.list(decode.at(path, decoder)))
  value
}

fn fields() -> Decoder(List(String)) {
  decode.dict(decode.string, decode.dynamic)
  |> decode.map(fn(found) { dict.keys(found) |> list.sort(string.compare) })
}

pub fn both_objects_carry_the_name_of_the_agent_test() -> Nil {
  let check = fn(object, kind) {
    assert look(object, ["kind"], decode.string) == kind
    assert look(object, ["metadata", "name"], decode.string) == "sandbox-a-1"
    let label = ["metadata", "labels", "kumonren.dev/sandbox"]
    assert look(object, label, decode.string) == "a-1"
  }
  check(manifest.pod(settings(), name(), domain.Asked(None, None)), "Pod")
  check(manifest.claim(settings(), name()), "PersistentVolumeClaim")
}

pub fn pod_has_no_rights_test() -> Nil {
  assert !pod(["spec", "automountServiceAccountToken"], decode.bool)
  assert !pod(["spec", "enableServiceLinks"], decode.bool)
  let user = fn(field) { pod(["spec", "securityContext", field], decode.int) }
  assert user("runAsUser") == 10_001
  assert user("runAsGroup") == 10_001
  assert user("fsGroup") == 10_001
  let security = ["spec", "securityContext"]
  assert pod(list.append(security, ["runAsNonRoot"]), decode.bool)
  let seccomp = list.append(security, ["seccompProfile", "type"])
  assert pod(seccomp, decode.string) == "RuntimeDefault"
  let change = list.append(security, ["fsGroupChangePolicy"])
  assert pod(change, decode.string) == "OnRootMismatch"
  assert !container(
    ["securityContext", "allowPrivilegeEscalation"],
    decode.bool,
  )
  assert container(
      ["securityContext", "capabilities", "drop"],
      decode.list(decode.string),
    )
    == ["ALL"]
  assert container(["securityContext", "capabilities"], fields()) == ["drop"]
}

pub fn only_the_disk_and_tmp_can_be_written_test() -> Nil {
  assert container(["securityContext", "readOnlyRootFilesystem"], decode.bool)
  let mount = {
    use name <- decode.field("name", decode.string)
    use path <- decode.field("mountPath", decode.string)
    decode.success(#(name, path))
  }
  assert container(["volumeMounts"], decode.list(mount))
    == [#("files", "/sandbox"), #("temporary", "/tmp")]
  // The file behind it is on the node and has no limit of its size.
  assert container(["terminationMessagePath"], decode.string)
    == "/root/termination-log"
}

pub fn nothing_else_reaches_the_pod_test() -> Nil {
  // A field such as hostNetwork or env would show up here.
  assert pod(["spec"], fields())
    == [
      "automountServiceAccountToken", "containers", "enableServiceLinks",
      "imagePullSecrets", "nodeSelector", "restartPolicy", "securityContext",
      "terminationGracePeriodSeconds", "tolerations", "volumes",
    ]
  assert container([], fields())
    == [
      "command", "image", "imagePullPolicy", "name", "resources",
      "securityContext", "terminationMessagePath", "volumeMounts",
    ]
  let volume = {
    use fields <- decode.then(fields())
    use claim <- decode.then(decode.optionally_at(
      ["persistentVolumeClaim", "claimName"],
      "",
      decode.string,
    ))
    decode.success(#(fields, claim))
  }
  assert pod(["spec", "volumes"], decode.list(volume))
    == [
      #(["name", "persistentVolumeClaim"], "sandbox-a-1"),
      #(["emptyDir", "name"], ""),
    ]
}

pub fn a_dead_pod_stays_dead_and_ends_quickly_test() -> Nil {
  assert pod(["spec", "restartPolicy"], decode.string) == "Never"
  assert pod(["spec", "terminationGracePeriodSeconds"], decode.int) == 1
}

pub fn limits_come_from_the_operator_test() -> Nil {
  assert container(["image"], decode.string) == "sandbox:1"
  let amounts = decode.dict(decode.string, decode.string)
  assert container(["resources", "limits"], amounts)
    == dict.from_list([
      #("cpu", "2"),
      #("memory", "1024Mi"),
      #("ephemeral-storage", "2Gi"),
    ])
  assert container(["resources", "requests"], amounts)
    == dict.from_list([#("cpu", "100m"), #("memory", "1024Mi")])
}

pub fn claim_holds_the_disk_test() -> Nil {
  let claim = manifest.claim(settings(), name())
  let modes = decode.list(decode.string)
  assert look(claim, ["spec", "accessModes"], modes) == ["ReadWriteOnce"]
  let size = ["spec", "resources", "requests", "storage"]
  assert look(claim, size, decode.string) == "3Gi"
  // Without the field the cluster takes its default class.
  assert look(claim, ["spec"], fields()) == ["accessModes", "resources"]
  let chosen =
    manifest.claim(Settings(..settings(), storage_class: Some("fast")), name())
  assert look(chosen, ["spec", "storageClassName"], decode.string) == "fast"
}

pub fn a_named_image_and_size_replace_those_of_the_installation_test() -> Nil {
  let data = domain.AskedImage("data", "registry/data@sha256:1")
  let large = domain.AskedSize("large", 4, 8192)
  let object =
    manifest.pod(settings(), name(), domain.Asked(Some(data), Some(large)))
  let labelled = fn(key) {
    look(object, ["metadata", "labels", key], decode.string)
  }
  assert labelled("kumonren.dev/image") == "data"
  assert labelled("kumonren.dev/size") == "large"
  let limits = {
    use image <- decode.field("image", decode.string)
    use cpus <- decode.subfield(["resources", "limits", "cpu"], decode.string)
    use memory <- decode.subfield(
      ["resources", "limits", "memory"],
      decode.string,
    )
    decode.success(#(image, cpus, memory))
  }
  assert look(object, ["spec", "containers"], decode.list(limits))
    == [#("registry/data@sha256:1", "4", "8192Mi")]
}

fn runtime(placement: manifest.Placement) -> Option(String) {
  let settings = Settings(..settings(), placement:)
  let decoder =
    decode.optionally_at(
      ["spec", "runtimeClassName"],
      None,
      decode.optional(decode.string),
    )
  let pod = manifest.pod(settings, name(), domain.Asked(None, None))
  let assert Ok(found) = json.parse(json.to_string(pod), decoder)
  found
}

fn placed(runtime: String) -> String {
  "{\"nodeSelector\":{},\"tolerations\":[],\"imagePullSecrets\":[],"
  <> "\"imagePullPolicy\":\"Never\""
  <> runtime
  <> "}"
}

/// Only the class that the operator names, and the default of the cluster
/// without one.
pub fn a_sandbox_runs_under_the_runtime_class_of_the_operator_test() -> Nil {
  assert runtime(manifest.defaults()) == None
  use without <- list.each(["", ",\"runtimeClassName\":\"\""])
  let assert Ok(none) = manifest.placement(placed(without))
  assert runtime(none) == None
  let assert Ok(named) =
    manifest.placement(placed(",\"runtimeClassName\":\"gvisor\""))
  assert runtime(named) == Some("gvisor")
}

pub fn a_text_that_names_no_runtime_class_is_refused_test() -> Nil {
  use name <- list.each(["Gvisor", "a b", "-kata", "kata-", "a/b"])
  assert manifest.placement(placed(",\"runtimeClassName\":\"" <> name <> "\""))
    == Error(manifest.InvalidRuntimeClass(name))
}

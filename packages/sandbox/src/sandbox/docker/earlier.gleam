//// Sandboxes of release 0.2.0, which OpenShell ran on Docker. Their files are in
//// volumes that say nothing of the sandbox; only the containers do. The first
//// start here notes the volume in the label of our own, see `manifest.volume`,
//// and mounts it: nothing is copied and nothing of the old is removed, so the
//// return to 0.2.0 finds it all.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{type Option}
import gleam/result
import gleam/string
import sandbox/domain.{type Name}

/// What the containers of this sandbox have as labels.
pub fn labels(name: Name) -> List(#(String, String)) {
  [
    #("openshell.ai/sandbox-namespace", "kumonren"),
    #("openshell.ai/sandbox-name", called(name)),
  ]
}

/// OpenShell took 19 characters: a longer name is there as its hash.
fn called(name: Name) -> String {
  let value = domain.value(name)
  use <- bool.guard(string.length(value) <= 19, value)
  let hash =
    crypto.hash(crypto.Sha256, bit_array.from_string(value))
    |> bit_array.base16_encode
    |> string.lowercase
  "h-" <> string.slice(hash, 0, 17)
}

/// What is left of it: the containers, and the volume that one of them had as
/// `/sandbox`.
pub type Left {
  Left(containers: List(String), disk: Option(String))
}

/// Reads the list of these containers.
pub fn read(body: String) -> Result(Left, json.DecodeError) {
  let mount = {
    use name <- decode.optional_field("Name", "", decode.string)
    use target <- decode.field("Destination", decode.string)
    decode.success(#(target, name))
  }
  let container = {
    use id <- decode.field("Id", decode.string)
    use mounts <- decode.field("Mounts", decode.list(mount))
    decode.success(#(id, mounts))
  }
  use found <- result.map(json.parse(body, decode.list(container)))
  let disk =
    list.flat_map(found, fn(container) { container.1 })
    |> list.key_find("/sandbox")
    |> option.from_result
  Left(list.map(found, fn(container) { container.0 }), disk)
}

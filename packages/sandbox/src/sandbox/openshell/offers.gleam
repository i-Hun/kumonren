//// What a chosen image and size mean for a sandbox of OpenShell. Pure.

import gleam/bit_array
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import protobuf.{type Fields} as wire
import sandbox/domain.{type Asked, type Made, Made}

/// Image, processors and memory: what was asked for in place of the defaults.
pub fn template(
  asked: Asked,
  image: String,
  cpus: Int,
  memory_mb: Int,
) -> #(String, Int, Int) {
  let image = case asked.image {
    Some(chosen) -> chosen.reference
    None -> image
  }
  case asked.size {
    Some(size) -> #(image, size.cpus, size.memory_mb)
    None -> #(image, cpus, memory_mb)
  }
}

/// The names that the sandbox is made with, for `read_made`.
pub fn labels(asked: Asked) -> List(#(String, String)) {
  option.values([
    option.map(asked.image, fn(image) { #(domain.image_label, image.name) }),
    option.map(asked.size, fn(size) { #(domain.size_label, size.name) }),
  ])
}

/// What a `Sandbox` says that it was made with, in the labels of its
/// `ObjectMeta`.
pub fn read_made(sandbox: Fields) -> Result(Option(Made), wire.Malformed) {
  use metadata <- result.try(wire.read(wire.get_bytes(sandbox, 1)))
  use labels <- result.map(wire.get_all(metadata, 4) |> list.try_map(wire.read))
  let value = fn(key) {
    list.find(labels, fn(label) {
      wire.get_bytes(label, 1) == bit_array.from_string(key)
    })
    |> result.try(fn(label) { bit_array.to_string(wire.get_bytes(label, 2)) })
    |> option.from_result
  }
  Some(Made(value(domain.image_label), value(domain.size_label)))
}

/// The limits of a `SandboxTemplate`.
pub fn resources(cpus: Int, memory_mb: Int) -> BitArray {
  let limits =
    structure([
      #("cpu", wire.text(3, int.to_string(cpus))),
      #("memory", wire.text(3, int.to_string(memory_mb) <> "Mi")),
    ])
  structure([#("limits", wire.bytes(5, limits))])
}

/// `google.protobuf.Struct` of values that are encoded already.
fn structure(entries: List(#(String, BitArray))) -> BitArray {
  case entries {
    [] -> <<>>
    [#(key, value), ..rest] -> {
      let entry = wire.message([wire.text(1, key), wire.bytes(2, value)])
      bit_array.append(wire.bytes(1, entry), structure(rest))
    }
  }
}

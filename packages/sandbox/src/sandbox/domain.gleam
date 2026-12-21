//// Rules of a sandbox. Pure: no Docker, Kubernetes, network or clock.

import gleam/bool
import gleam/list
import gleam/result
import gleam/string

const name_limit = 40

const name_characters = "abcdefghijklmnopqrstuvwxyz0123456789-"

/// The name of the agent that owns the sandbox. It becomes a part of container
/// and disk names, so it allows little. Only `name` can build one.
pub opaque type Name {
  Name(value: String)
}

/// What a sandbox may use. Nobody can ask for more than the operator set.
pub type Limits {
  Limits(memory_mb: Int, cpus: Int, processes: Int)
}

pub type Specification {
  Specification(
    name: Name,
    /// A personal agent keeps `/work` on a disk of its own. Without a disk
    /// `/work` disappears with the sandbox.
    keeps_work: Bool,
    /// Only this sandbox and its engine know the token.
    token: String,
  )
}

pub type State {
  /// Ready for commands.
  Running
  /// Exists and is not ready yet.
  Starting
  /// Not there. A disk may still exist.
  Absent
}

pub fn name(value: String) -> Result(Name, Nil) {
  let characters = string.to_graphemes(value)
  let allowed = list.all(characters, string.contains(name_characters, _))
  let length = list.length(characters)
  use <- bool.guard(!allowed || length == 0 || length > name_limit, Error(Nil))
  use first <- result.try(list.first(characters))
  use last <- result.try(list.last(characters))
  case first == "-" || last == "-" {
    True -> Error(Nil)
    False -> Ok(Name(value))
  }
}

pub fn value(name: Name) -> String {
  name.value
}

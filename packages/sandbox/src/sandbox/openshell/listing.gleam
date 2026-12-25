//// What the gateway of OpenShell says about its sandboxes, and how it calls
//// them. Pure. The numbers are those of `proto/openshell.proto`.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/list
import gleam/result
import gleam/string
import protobuf.{type Fields, type Malformed} as wire
import sandbox/domain.{type Name, type State}

/// OpenShell takes no longer name of a sandbox.
const name_limit = 19

/// Keeps the whole name of a sandbox whose name OpenShell cannot take.
pub const name_label = "kumonren.dev/name"

/// What OpenShell calls the sandbox of this name: the name itself, or the
/// beginning of its hash when it is too long.
pub fn called(name: Name) -> String {
  let value = domain.value(name)
  use <- bool.guard(string.length(value) <= name_limit, value)
  let hash =
    crypto.hash(crypto.Sha256, bit_array.from_string(value))
    |> bit_array.base16_encode
    |> string.lowercase
  "h-" <> string.slice(hash, 0, name_limit - 2)
}

/// `Sandbox.status.phase`
pub fn observed(sandbox: Fields) -> Result(State, Malformed) {
  use status <- result.map(wire.read(wire.get_bytes(sandbox, 3)))
  phase(wire.get_number(status, 6))
}

/// A broken one counts too, because it may still take memory.
pub fn is_awake(state: State) -> Bool {
  state != domain.Stopped
}

/// The names of the sandboxes in a `ListSandboxesResponse` that are in these
/// states. One with a name that is not ours is none of our business.
pub fn read_names(
  fields: Fields,
  wanted: fn(State) -> Bool,
) -> Result(List(Name), Malformed) {
  let read = fn(sandbox) {
    use sandbox <- result.try(wire.read(sandbox))
    use metadata <- result.try(wire.read(wire.get_bytes(sandbox, 1)))
    use state <- result.try(observed(sandbox))
    use whole <- result.map(labelled(metadata))
    #(whole, state)
  }
  use sandboxes <- result.map(wire.get_all(fields, 1) |> list.try_map(read))
  use #(name, state) <- list.filter_map(sandboxes)
  case wanted(state) {
    True -> name
    False -> Error(OtherState)
  }
}

/// Why a sandbox is left out of a list.
type NotListed {
  ForeignName
  OtherState
}

/// The name of a sandbox from its `ObjectMeta`: the one in our label when its
/// short form is the name of the sandbox, else the name of the sandbox. An
/// inner error is a name that is not ours.
fn labelled(metadata: Fields) -> Result(Result(Name, NotListed), Malformed) {
  // ObjectMeta.labels
  use labels <- result.map(wire.get_all(metadata, 4) |> list.try_map(wire.read))
  let short = bit_array.to_string(wire.get_bytes(metadata, 2))
  let whole = {
    use label <- result.try(
      list.find(labels, fn(label) {
        wire.get_bytes(label, 1) == bit_array.from_string(name_label)
      }),
    )
    use value <- result.try(bit_array.to_string(wire.get_bytes(label, 2)))
    use name <- result.try(domain.name(value) |> result.replace_error(Nil))
    case Ok(called(name)) == short {
      True -> Ok(name)
      False -> Error(Nil)
    }
  }
  use <- result.lazy_or(whole |> result.replace_error(ForeignName))
  use short <- result.try(short |> result.replace_error(ForeignName))
  domain.name(short) |> result.replace_error(ForeignName)
}

/// `SandboxPhase`. The main process only sleeps, so its end is a failure too.
fn phase(number: Int) -> State {
  case number {
    2 -> domain.Running
    3 | 9 -> domain.Broken
    7 | 12 -> domain.Stopped
    _ -> domain.Changing
  }
}

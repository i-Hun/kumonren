//// Runs sandboxes through the gateway of OpenShell, a separate service.
//// Messages follow `proto/openshell.proto` of version 0.1.11. The numbers in
//// this file are the field numbers of that file.

import ffi.{type Channel}
import gleam/bit_array
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/result
import sandbox/domain.{
  type Command, type Denial, type Host, type Name, type Output, type State,
}
import sandbox/openshell/journal
import sandbox/openshell/policy
import sandbox/openshell/wire.{type Fields}
import sandbox/ports.{type Driver, type DriverError, Driver}

pub type Settings {
  Settings(image: String, memory_mb: Int, cpus: Int, hosts: List(Host))
}

const service = "/openshell.v1.OpenShell/"

/// A start and a stop answer when they are done, usually within three seconds.
/// Without an answer the gateway goes on with them.
const answer_ms = 30_000

/// Added to the time of a command, for the way there and back.
const spare_ms = 20_000

pub fn driver(channel: Channel, settings: Settings) -> Driver {
  let change = fn(method, name, fields) {
    ask(channel, method, [about(2), wire.text(1, domain.value(name)), ..fields])
    |> result.replace(Nil)
  }
  Driver(
    state: state(channel, _),
    awake: fn() { names(channel, is_awake, <<>>, []) },
    need: fn(_) { Nil },
    create: create(channel, settings, _),
    start: change("StartSandbox", _, []),
    stop: change("StopSandbox", _, []),
    remove: fn(name) {
      let message = [
        about(2),
        wire.text(1, domain.value(name)),
        wire.flag(3, True),
      ]
      removal(send(channel, "DeleteSandbox", message))
    },
    run: fn(name, command) { run(channel, name, command) },
    refresh: refresh(channel, settings, _),
    // A stopped one too: its last denials may be new.
    recorded: fn() { names(channel, fn(_) { True }, <<>>, []) },
    denials: fn(name, since) { denials(channel, name, since) },
    wait: fn() { process.sleep(250) },
  )
}

/// What `DeleteSandbox` answered. A sandbox that is not there (status 5) is
/// removed, as for Kubernetes.
pub fn removal(answer: Result(a, ffi.Failure)) -> Result(Nil, DriverError) {
  case answer {
    Ok(_) | Error(ffi.Refused(status: 5, ..)) -> Ok(Nil)
    Error(failure) -> Error(driver_error(failure))
  }
}

/// `WorkspaceSelector`: we use the one workspace that always exists.
fn about(field: Int) -> BitArray {
  wire.bytes(field, wire.text(1, "default"))
}

fn state(channel: Channel, name: Name) -> Result(State, DriverError) {
  let message = [about(2), wire.text(1, domain.value(name))]
  case send(channel, "GetSandbox", message) {
    Error(ffi.Refused(status: 5, ..)) -> Ok(domain.Absent)
    Error(failure) -> Error(driver_error(failure))
    Ok(fields) -> {
      // SandboxResponse.sandbox
      use sandbox <- result.try(inner(fields, 1))
      observed(sandbox) |> result.replace_error(unreadable)
    }
  }
}

const unreadable = ports.Refused("unreadable sandbox")

/// `Sandbox.status.phase`
fn observed(sandbox: Fields) -> Result(State, Nil) {
  use status <- result.map(wire.read(wire.get_bytes(sandbox, 3)))
  phase(wire.get_number(status, 6))
}

/// The sandboxes in these states. `page` is the token of the page, empty for the
/// first one.
fn names(
  channel: Channel,
  wanted: fn(State) -> Bool,
  page: BitArray,
  before: List(Name),
) -> Result(List(Name), DriverError) {
  let message = [about(4), wire.number(1, 1000), wire.bytes(2, page)]
  use fields <- result.try(ask(channel, "ListSandboxes", message))
  use found <- result.try(
    read_names(fields, wanted) |> result.replace_error(unreadable),
  )
  let found = list.append(before, found)
  // ListSandboxesResponse.next_page_token
  case wire.get_bytes(fields, 2) {
    <<>> -> Ok(found)
    page -> names(channel, wanted, page, found)
  }
}

pub fn is_awake(state: State) -> Bool {
  state != domain.Stopped
}

/// The names of the sandboxes in a `ListSandboxesResponse` that are in these
/// states. One with a name that is not ours is none of our business.
pub fn read_names(
  fields: Fields,
  wanted: fn(State) -> Bool,
) -> Result(List(Name), Nil) {
  let read = fn(sandbox) {
    use sandbox <- result.try(wire.read(sandbox))
    use metadata <- result.try(wire.read(wire.get_bytes(sandbox, 1)))
    use state <- result.map(observed(sandbox))
    #(bit_array.to_string(wire.get_bytes(metadata, 2)), state)
  }
  use sandboxes <- result.map(wire.get_all(fields, 1) |> list.try_map(read))
  use #(name, state) <- list.filter_map(sandboxes)
  case wanted(state) {
    True -> result.try(name, domain.name)
    False -> Error(Nil)
  }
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

fn create(
  channel: Channel,
  settings: Settings,
  name: Name,
) -> Result(Nil, DriverError) {
  let limits =
    structure([
      #("cpu", wire.text(3, int.to_string(settings.cpus))),
      #("memory", wire.text(3, int.to_string(settings.memory_mb) <> "Mi")),
    ])
  let template = [
    wire.text(1, settings.image),
    wire.bytes(7, structure([#("limits", wire.bytes(5, limits))])),
  ]
  let specification = [
    wire.bytes(6, wire.message(template)),
    wire.bytes(7, policy.policy(settings.hosts)),
    wire.texts(12, ["sleep", "infinity"]),
  ]
  let message = [
    about(7),
    wire.text(2, domain.value(name)),
    wire.bytes(1, wire.message(specification)),
  ]
  case send(channel, "CreateSandbox", message) {
    // Another caller was faster.
    Ok(_) | Error(ffi.Refused(status: 6, ..)) -> Ok(Nil)
    Error(failure) -> Error(driver_error(failure))
  }
}

/// OpenShell numbers the policies of a sandbox and gives an equal one no new
/// number. The policy holds when the sandbox says that it loaded this number.
fn refresh(
  channel: Channel,
  settings: Settings,
  name: Name,
) -> Result(Bool, DriverError) {
  let message = [
    about(10),
    wire.text(1, domain.value(name)),
    wire.bytes(2, policy.policy(settings.hosts)),
  ]
  case send(channel, "UpdateConfig", message) {
    // Another caller changed it at the same time.
    Error(ffi.Refused(status: 10, ..)) -> Ok(False)
    Error(failure) -> Error(driver_error(failure))
    Ok(answer) -> {
      let message = [about(2), wire.text(1, domain.value(name))]
      use fields <- result.try(ask(channel, "GetSandbox", message))
      use sandbox <- result.try(inner(fields, 1))
      use status <- result.map(inner(sandbox, 3))
      // SandboxStatus.current_policy_version
      wire.get_number(status, 7) >= wire.get_number(answer, 1)
    }
  }
}

fn denials(
  channel: Channel,
  name: Name,
  since: Int,
) -> Result(List(Denial), DriverError) {
  let message = [
    about(6),
    wire.text(1, domain.value(name)),
    wire.bytes(103, journal.time(since)),
    // Not what the gateway itself writes about the sandbox.
    wire.text(4, "sandbox"),
  ]
  use answer <- result.try(ask(channel, "GetSandboxLogs", message))
  journal.denials(answer)
  |> result.replace_error(ports.Refused("unreadable log of a sandbox"))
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

fn run(
  channel: Channel,
  name: Name,
  command: Command,
) -> Result(Output, DriverError) {
  let seconds = domain.seconds(command)
  // The script has its own limit. This one is for a sandbox that hangs.
  let limit = seconds + 10
  let message = [
    about(12),
    wire.text(1, domain.value(name)),
    wire.texts(2, [
      "/usr/local/bin/run-command.sh",
      int.to_string(seconds),
      int.to_string(domain.output_limit),
      domain.text(command),
    ]),
    wire.bytes(105, wire.number(1, limit)),
    wire.flag(10, True),
  ]
  let printed =
    ffi.call_grpc(
      channel,
      path: service <> "ExecSandbox",
      message: wire.message(message),
      timeout_ms: limit * 1000 + spare_ms,
      from: <<>>,
      with: collect,
    )
  use printed <- result.try(printed |> result.map_error(driver_error))
  bit_array.to_string(printed)
  |> result.try(domain.read_output)
  // The sandbox died in the middle, so nobody knows what the command did.
  |> result.replace_error(ports.Unavailable(
    "the command ended without a result",
  ))
}

/// `ExecSandboxEvent`: keeps what goes to standard output.
fn collect(printed: BitArray, event: BitArray) -> BitArray {
  let output = {
    use fields <- result.try(wire.read(event))
    wire.read(wire.get_bytes(fields, 1))
  }
  case output {
    Ok(output) -> bit_array.append(printed, wire.get_bytes(output, 1))
    Error(Nil) -> printed
  }
}

fn ask(
  channel: Channel,
  method: String,
  message: List(BitArray),
) -> Result(Fields, DriverError) {
  send(channel, method, message) |> result.map_error(driver_error)
}

fn send(
  channel: Channel,
  method: String,
  message: List(BitArray),
) -> Result(Fields, ffi.Failure) {
  use answer <- result.try(
    ffi.call_grpc(
      channel,
      path: service <> method,
      message: wire.message(message),
      timeout_ms: answer_ms,
      from: <<>>,
      with: fn(_, bytes) { bytes },
    )
    |> result.map_error(fn(failure) {
      case failure {
        ffi.Timeout -> ffi.Unreachable(method <> " got no answer in time")
        _ -> failure
      }
    }),
  )
  wire.read(answer)
  |> result.replace_error(ffi.Refused(2, "unreadable answer to " <> method))
}

fn inner(fields: Fields, field: Int) -> Result(Fields, DriverError) {
  wire.read(wire.get_bytes(fields, field))
  |> result.replace_error(unreadable)
}

fn driver_error(failure: ffi.Failure) -> DriverError {
  case failure {
    ffi.Timeout -> ports.Unavailable("OpenShell did not answer in time")
    ffi.Unreachable(detail:) -> ports.Unavailable("OpenShell: " <> detail)
    ffi.Refused(status: 14, message:) ->
      ports.Unavailable("OpenShell: " <> message)
    // Not found or not ready.
    ffi.Refused(status: 5, ..) | ffi.Refused(status: 9, ..) -> ports.NotRunning
    ffi.Refused(status:, message:) ->
      ports.Refused("OpenShell " <> int.to_string(status) <> ": " <> message)
  }
}

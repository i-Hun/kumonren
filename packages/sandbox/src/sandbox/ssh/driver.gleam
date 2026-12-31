//// Runs every sandbox as a set of namespaces and a directory on one other
//// host, reached over SSH. It has no images, sizes or way to the internet.

import ffi
import gleam/bit_array
import gleam/erlang/process
import gleam/list
import gleam/option.{None}
import gleam/result
import gleam/string
import sandbox/domain.{type Command, type Name, type Output}
import sandbox/ports.{type Driver, type DriverError, Driver}
import sandbox/script
import sandbox/ssh/remote

/// One command line on the other host: the line, what it gets on standard
/// input and how many milliseconds it may take.
pub type Transport =
  fn(String, BitArray, Int) -> Result(#(Int, BitArray, BitArray), Unknown)

/// The line did not end as it should: nobody knows what it did.
pub type Unknown {
  Unknown(detail: String)
}

/// Time for a step of the driver itself.
const step_ms = 30_000

/// The exit status of a command that did not run, see `remote`.
const not_running = 3

/// More than any command may print, its last line included.
const limit_bytes = 300_000

/// Nothing is sent before the first operation. `root` is the directory of the
/// sandboxes on the other host, an absolute path without spaces at its ends.
pub fn driver(transport: Transport, root root: String) -> Driver {
  let step = fn(name, step) { done(transport, remote.line(step, root:, name:)) }
  let start = fn(name) { step(name, remote.Start) |> result.replace(Nil) }
  let stop = fn(name) { step(name, remote.Stop) |> result.replace(Nil) }
  let seen = fn(name) {
    use said <- result.try(step(name, remote.State))
    state(said)
  }
  Driver(
    state: seen,
    awake: fn() {
      use said <- result.map(done(transport, remote.list_awake(root)))
      string.split(said, "\n")
      |> list.filter_map(domain.name)
    },
    need: fn(_) { Nil },
    create: fn(name, _, _) { start(name) },
    start: fn(name, _) { start(name) },
    stop:,
    remove: fn(name) { step(name, remote.Remove) |> result.replace(Nil) },
    run: fn(name, command) { run(transport, root, name, command) },
    // No sandbox reaches any host, so each list holds already.
    refresh: fn(_, _) { Ok(ports.HostsInForce) },
    at: fn(_) { Ok(None) },
    recorded: fn() { Ok([]) },
    decisions: fn(_, _) { Ok([]) },
    diagnose: fn(name) {
      seen(name) |> result.map(domain.Look(_, domain.NotRecorded))
    },
    made: fn(_) { Ok(None) },
    wait: fn() { process.sleep(250) },
  )
}

/// Runs a step that ends with status 0, and gives what it said.
fn done(transport: Transport, line: String) -> Result(String, DriverError) {
  use #(status, output, errors) <- result.try(
    transport(line, <<>>, step_ms) |> result.map_error(unavailable),
  )
  case status {
    0 -> Ok(text(output))
    // Ended by a signal or cut off: nobody knows how far the step came.
    _ if status < 0 -> Error(ports.Unavailable("the step ended without status"))
    _ -> Error(ports.Refused("SSH host: " <> string.trim(text(errors))))
  }
}

fn state(said: String) -> Result(domain.State, DriverError) {
  case string.trim(said) {
    "absent" -> Ok(domain.Absent)
    "running" -> Ok(domain.Running)
    "changing" -> Ok(domain.Changing)
    "stopped" -> Ok(domain.Stopped)
    other -> Error(ports.Refused("SSH host: unreadable state " <> other))
  }
}

fn run(
  transport: Transport,
  root: String,
  name: Name,
  command: Command,
) -> Result(Output, DriverError) {
  let line =
    remote.line(
      remote.Enter(script.arguments(command, script: script.path)),
      root:,
      name:,
    )
  let input = bit_array.from_string(domain.text(command))
  let limit_ms = domain.seconds(command) * 1000 + step_ms
  let lost = ports.Unavailable("the command ended without a result")
  use #(status, output, errors) <- result.try(
    transport(line, input, limit_ms) |> result.map_error(unavailable),
  )
  case status {
    0 -> domain.read_output(text(output)) |> result.replace_error(lost)
    _ if status == not_running -> Error(ports.NotRunning)
    _ ->
      Error(case string.trim(text(errors)) {
        "" -> lost
        said -> ports.Unavailable(said)
      })
  }
}

fn unavailable(unknown: Unknown) -> DriverError {
  ports.Unavailable(unknown.detail)
}

fn text(bytes: BitArray) -> String {
  bit_array.to_string(bytes) |> result.unwrap("")
}

/// The transport through the SSH client.
pub fn over(
  host: String,
  port: Int,
  user: String,
  keys: String,
  host_key: String,
) -> Transport {
  ffi.ssh_transport(host, port, user, keys, host_key, limit_bytes, Unknown)
}

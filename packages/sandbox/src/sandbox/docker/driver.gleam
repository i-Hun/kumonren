//// Runs every sandbox as a container of this computer with a volume for its
//// files and a network for itself. The proxy has a place in each of these
//// networks, and nothing else leads out of them. A stop removes the container
//// and the network, so the next start has the image of today.

import gleam/bit_array
import gleam/bool
import gleam/erlang/process
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import sandbox/docker/api.{type Answer, type Engine, type Failure}
import sandbox/docker/earlier.{type Left, Left}
import sandbox/docker/images
import sandbox/docker/manifest.{type Settings, Place}
import sandbox/docker/status.{type Container, type Network}
import sandbox/domain.{type Asked, type Command, type Name, type Output}
import sandbox/ports.{type Driver, type DriverError, Driver}
import sandbox/script

/// Added to the time of a command, for the way there and back.
const spare_ms = 30_000

/// The last line of the script and the frames around the output, with space to
/// spare. The script never makes the output itself longer than its limit.
const spare_bytes = 200_000

/// How often another place is tried when one is taken.
const attempts = 5

/// Nothing is sent before the first operation. The proxy, not the driver, knows
/// the allowed hosts.
pub fn driver(engine: Engine, settings: Settings) -> Driver {
  let object = manifest.object_name(settings, _)
  let start = fn(name, asked) { start(engine, settings, name, asked) }
  let container = fn(name) {
    find(
      engine,
      "/containers/" <> object(name) <> "/json",
      status.read_container,
    )
  }
  Driver(
    state: fn(name) {
      use container <- result.try(container(name))
      status.state(container, disk: _)
      |> seen(container, engine, object(name), name)
    },
    awake: fn() {
      use all <- result.map(listed(engine, settings))
      use one <- list.filter_map(all)
      case one.status {
        status.Created -> Error(Nil)
        status.Alive | status.Leaving | status.Over -> Ok(one.name)
      }
    },
    need: fn(_) { Nil },
    create: fn(name, _, asked) { start(name, asked) },
    start:,
    stop: stop(engine, settings, _),
    remove: remove(engine, settings, _),
    run: fn(name, command) { run(engine, object(name), command) },
    // The proxy has the list of each sandbox, asks who calls and writes down
    // what it refuses. Only its place in the network may be lost: somebody made
    // its container anew.
    refresh: fn(name, _) {
      use network <- result.try(network(engine, object(name)))
      case network {
        None -> Error(ports.NotRunning)
        Some(network) ->
          attach(engine, settings, name, network)
          |> result.replace(ports.HostsInForce)
      }
    },
    at: fn(address) {
      use all <- result.map(listed(engine, settings))
      list.find(all, fn(one) { list.contains(one.addresses, address) })
      |> result.map(fn(one) { one.name })
      |> option.from_result
    },
    diagnose: fn(name) {
      use container <- result.try(container(name))
      use state <- result.map(
        status.state(container, disk: _)
        |> seen(container, engine, object(name), name),
      )
      domain.Look(state, case container {
        Some(container) -> domain.Seen(container.id, status.instance(container))
        None -> domain.NoInstance
      })
    },
    made: fn(name) { container(name) |> result.map(status.made) },
    wait: fn() { process.sleep(250) },
  )
}

/// Asks for the disk only without a container, which always has one.
fn seen(
  state: fn(Bool) -> domain.State,
  container: Option(Container),
  engine: Engine,
  object: String,
  name: Name,
) -> Result(domain.State, DriverError) {
  case container {
    Some(_) -> Ok(state(True))
    None -> disk(engine, object, name) |> result.map(fn(d) { state(d != None) })
  }
}

/// The volume with the files: ours, the one that ours names, or the one of an
/// earlier release that no start has noted yet.
fn disk(
  engine: Engine,
  object: String,
  name: Name,
) -> Result(Option(String), DriverError) {
  use own <- result.try(find(engine, "/volumes/" <> object, status.read_disk))
  case own {
    Some(disk) -> Ok(Some(disk))
    None -> left(engine, name) |> result.map(fn(left) { left.disk })
  }
}

fn left(engine: Engine, name: Name) -> Result(Left, DriverError) {
  let query = "?all=true&" <> api.labelled(earlier.labels(name))
  find(engine, "/containers/json" <> query, earlier.read)
  |> result.map(option.unwrap(_, Left([], None)))
}

/// Each step is fine with what an earlier, lost start has made.
fn start(
  engine: Engine,
  settings: Settings,
  name: Name,
  asked: Asked,
) -> Result(Nil, DriverError) {
  let object = manifest.object_name(settings, name)
  use disk <- result.try(ready_disk(engine, settings, name))
  use network <- result.try(ready_network(engine, settings, name, attempts))
  use _ <- result.try(attach(engine, settings, name, network))
  let container = manifest.container(settings, name, asked, disk, network.place)
  let path = "/containers/create?name=" <> object
  use made <- result.try(post(engine, path, Some(container), [201, 404, 409]))
  case made.status {
    // Docker looks for nothing else here.
    404 -> images.fetch(engine, manifest.image(settings, asked))
    _ -> {
      // 304: it runs already.
      let path = "/containers/" <> object <> "/start"
      use started <- result.try(answered(api.post(engine, path, None)))
      case started.status {
        204 | 304 -> Ok(Nil)
        // A stop took the network or the container away meanwhile. What is left
        // would fail at every start.
        404 -> {
          use _ <- result.try(delete(engine, container_path(object)))
          Error(ports.NotRunning)
        }
        _ -> {
          use _ <- result.try(delete(engine, container_path(object)))
          Error(status.refusal(started))
        }
      }
    }
  }
}

/// The volume to mount. Makes ours, and notes in it the one of an earlier
/// release. The containers of that release end first, at every start, because a
/// return to it runs them again: two sandboxes must not write to one disk.
fn ready_disk(
  engine: Engine,
  settings: Settings,
  name: Name,
) -> Result(String, DriverError) {
  let object = manifest.object_name(settings, name)
  use own <- result.try(find(engine, "/volumes/" <> object, status.read_disk))
  use <- bool.guard(own == Some(object), Ok(object))
  use left <- result.try(left(engine, name))
  use _ <- result.try(
    list.try_each(left.containers, fn(id) {
      post(engine, "/containers/" <> id <> "/stop?t=1", None, [204, 304, 404])
    }),
  )
  use <- option.lazy_unwrap(option.map(own, Ok))
  let volume = manifest.volume(settings, name, left.disk)
  post(engine, "/volumes/create", Some(volume), [200, 201])
  |> result.replace(option.unwrap(left.disk, object))
}

fn network(
  engine: Engine,
  object: String,
) -> Result(Option(Network), DriverError) {
  find(engine, "/networks/" <> object, status.read_network)
}

fn ready_network(
  engine: Engine,
  settings: Settings,
  name: Name,
  attempts: Int,
) -> Result(Network, DriverError) {
  let object = manifest.object_name(settings, name)
  use found <- result.try(network(engine, object))
  case found {
    Some(network) -> Ok(network)
    None -> {
      let place = Place(int.random(manifest.places))
      let wanted = Some(manifest.network(settings, name, place))
      let answer = answered(api.post(engine, "/networks/create", wanted))
      use made <- result.try(answer)
      case made.status {
        201 | 409 -> ready_network(engine, settings, name, attempts - 1)
        // Another network has these addresses.
        403 if attempts > 0 ->
          ready_network(engine, settings, name, attempts - 1)
        _ -> Error(status.refusal(made))
      }
    }
  }
}

/// Gives the proxy its place in the network. Without its container the sandbox
/// runs all the same, and only its way out is closed.
fn attach(
  engine: Engine,
  settings: Settings,
  name: Name,
  network: Network,
) -> Result(Nil, DriverError) {
  case list.contains(network.members, settings.gate) {
    True -> Ok(Nil)
    False -> {
      let object = manifest.object_name(settings, name)
      let path = "/networks/" <> object <> "/connect"
      // 403: another start was faster.
      post(engine, path, Some(manifest.gate(settings, network.place)), [
        200,
        403,
        404,
      ])
      |> result.replace(Nil)
    }
  }
}

fn container_path(object: String) -> String {
  // `v` removes the volumes without a name only.
  "/containers/" <> object <> "?force=true&v=true"
}

fn stop(
  engine: Engine,
  settings: Settings,
  name: Name,
) -> Result(Nil, DriverError) {
  let object = manifest.object_name(settings, name)
  use _ <- result.try(delete(engine, container_path(object)))
  let gate =
    json.object([
      #("Container", json.string(settings.gate)),
      #("Force", json.bool(True)),
    ])
  let path = "/networks/" <> object
  // It may not be there, or not be connected.
  use _ <- result.try(
    answered(api.post(engine, path <> "/disconnect", Some(gate))),
  )
  // 403: a start at the same time has put a container there, which keeps it.
  api.delete(engine, path)
  |> expect([204, 403, 404])
  |> result.replace(Nil)
}

fn remove(
  engine: Engine,
  settings: Settings,
  name: Name,
) -> Result(Nil, DriverError) {
  use _ <- result.try(stop(engine, settings, name))
  let object = manifest.object_name(settings, name)
  use files <- result.try(disk(engine, object, name))
  use left <- result.try(left(engine, name))
  use _ <- result.try(
    list.try_each(left.containers, fn(id) { delete(engine, container_path(id)) }),
  )
  // Ours last: it says where the files are.
  option.unwrap(files, object)
  |> list.wrap
  |> list.append([object])
  |> list.unique
  |> list.try_each(delete_volume(engine, _))
}

fn delete_volume(engine: Engine, volume: String) -> Result(Nil, DriverError) {
  let path = "/volumes/" <> volume
  use answer <- result.try(api.delete(engine, path) |> expect([204, 404, 409]))
  case answer.status {
    // Docker has not yet let go of its container.
    409 -> Error(ports.Unavailable("Docker: " <> api.message(answer)))
    _ -> Ok(Nil)
  }
}

fn run(
  engine: Engine,
  object: String,
  command: Command,
) -> Result(Output, DriverError) {
  let lost = status.command_failure(api.Lost)
  use printed <- result.try(
    api.exec(
      engine,
      object,
      manifest.user,
      script.direct(command),
      limit_ms: domain.seconds(command) * 1000 + spare_ms,
      limit_bytes: domain.output_limit + spare_bytes,
    )
    |> result.map_error(status.command_failure),
  )
  use text <- result.try(
    bit_array.to_string(printed) |> result.replace_error(lost),
  )
  domain.read_output(text) |> result.replace_error(lost)
}

fn listed(
  engine: Engine,
  settings: Settings,
) -> Result(List(status.Listed), DriverError) {
  let own = [#(manifest.installation_label, settings.installation)]
  let path = "/containers/json?all=true&" <> api.labelled(own)
  find(engine, path, status.read_list) |> result.map(option.unwrap(_, []))
}

fn find(
  engine: Engine,
  path: String,
  read: fn(String) -> Result(a, json.DecodeError),
) -> Result(Option(a), DriverError) {
  use answer <- result.try(api.get(engine, path) |> expect([200, 404]))
  case answer.status {
    404 -> Ok(None)
    _ ->
      read(answer.body)
      |> result.map(Some)
      |> result.replace_error(ports.Refused("Docker: unreadable answer"))
  }
}

fn post(
  engine: Engine,
  path: String,
  object: Option(Json),
  statuses: List(Int),
) -> Result(Answer, DriverError) {
  api.post(engine, path, object) |> expect(statuses)
}

/// A 409 means that somebody removes it already.
fn delete(engine: Engine, path: String) -> Result(Nil, DriverError) {
  api.delete(engine, path)
  |> expect([204, 404, 409])
  |> result.replace(Nil)
}

fn answered(answer: Result(a, Failure)) -> Result(a, DriverError) {
  result.map_error(answer, status.failure)
}

fn expect(
  answer: Result(Answer, Failure),
  statuses: List(Int),
) -> Result(Answer, DriverError) {
  use answer <- result.try(answered(answer))
  case list.contains(statuses, answer.status) {
    True -> Ok(answer)
    False -> Error(status.refusal(answer))
  }
}

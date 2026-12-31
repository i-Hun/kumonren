//// Runs every sandbox as a pod with a claim of its own, in one namespace.

import ffi
import gleam/bit_array
import gleam/erlang/process
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import sandbox/domain.{
  type Command, type Made, type Name, type Output, type State,
}
import sandbox/kubernetes/api.{type Answer, type Api, type Failure}
import sandbox/kubernetes/manifest.{type Settings}
import sandbox/kubernetes/status.{Claim}
import sandbox/ports.{type Driver, type DriverError, Driver}

const pods = "pods"

const claims = "persistentvolumeclaims"

/// Added to the time of a command, for the way there and back.
const spare_ms = 30_000

/// The last line of the script, with space to spare. The script never makes
/// the output itself longer than its limit.
const spare_bytes = 1000

/// The proxy that lets commands out to the hosts of the operator.
pub type Proxy {
  Proxy(host: String, port: Int)
}

/// Nothing is sent before the first operation. The proxy, not the driver, knows
/// the allowed hosts.
pub fn driver(api: Api, settings: Settings, proxy: Proxy) -> Driver {
  let start = fn(name, asked) {
    create(api, pods, manifest.pod(settings, name, asked))
  }
  let stop = fn(name) { delete(api, pods, name) }
  Driver(
    state: state(api, _),
    awake: fn() { awake(api) },
    need: fn(_) { Nil },
    // The claim first, so a pod without one has lost its disk.
    create: fn(name, _, asked) {
      use _ <- result.try(create(api, claims, manifest.claim(settings, name)))
      start(name, asked)
    },
    start:,
    stop:,
    // Kubernetes keeps the claim until its pod is gone.
    remove: fn(name) {
      use _ <- result.try(stop(name))
      delete(api, claims, name)
    },
    run: fn(name, command) { run(api, proxy, name, command) },
    // The proxy in front of the sandboxes has the list of each, asks who calls
    // and writes down what it refuses, so there is nothing to change here.
    refresh: fn(_, _) { Ok(ports.HostsInForce) },
    at: at(api, _),
    recorded: fn() { Ok([]) },
    decisions: fn(_, _) { Ok([]) },
    diagnose: diagnose(api, _),
    made: made(api, _),
    wait: fn() { process.sleep(250) },
  )
}

/// The pod first: `create` makes the claim before it, so a pod that is seen
/// already has its claim.
fn state(api: Api, name: Name) -> Result(State, DriverError) {
  use pod <- result.try(find(api, pods, name, status.read_pod))
  use claim <- result.map(find(api, claims, name, status.read_claim))
  status.state(pod, claim)
}

/// One read of the pod gives both, so they speak of the same instance.
fn diagnose(api: Api, name: Name) -> Result(domain.Look, DriverError) {
  let both = fn(body) {
    use pod <- result.try(status.read_pod(body))
    use seen <- result.map(status.read_instance(body))
    #(pod, seen)
  }
  use found <- result.try(find(api, pods, name, both))
  use claim <- result.map(find(api, claims, name, status.read_claim))
  let evidence = case found {
    None -> domain.NoInstance
    Some(#(_, #(uid, instance))) -> domain.Seen(uid, instance)
  }
  let pod = option.map(found, fn(found) { found.0 })
  domain.Look(status.state(pod, claim), evidence)
}

/// Without a pod the next start makes one, on the disk that there is. A pod
/// without its disk is replaced too.
fn made(api: Api, name: Name) -> Result(Option(Made), DriverError) {
  use pod <- result.try(find(api, pods, name, status.read_made))
  case option.flatten(pod) {
    None -> Ok(None)
    Some(made) -> {
      use claim <- result.map(find(api, claims, name, status.read_claim))
      case claim {
        None | Some(Claim(deletion: status.Deleting)) -> None
        Some(Claim(deletion: status.NotDeleted)) -> Some(made)
      }
    }
  }
}

/// The sandbox whose pod has this address.
fn at(api: Api, address: String) -> Result(Option(Name), DriverError) {
  let answer =
    api.get(
      api,
      pods
        <> "?labelSelector="
        <> manifest.label
        <> "&fieldSelector=status.podIP%3D"
        <> address,
    )
  use answer <- result.try(expect(answer, [200]))
  case status.read_awake(answer.body) {
    Ok([name]) -> Ok(Some(name))
    Ok(_) -> Ok(None)
    Error(_) -> Error(ports.Refused("Kubernetes: unreadable list of pods"))
  }
}

/// Of the pods, because a claim without one takes no memory and no attachment.
fn awake(api: Api) -> Result(List(Name), DriverError) {
  let answer = api.get(api, pods <> "?labelSelector=" <> manifest.label)
  use answer <- result.try(expect(answer, [200]))
  status.read_awake(answer.body)
  |> result.replace_error(ports.Refused("Kubernetes: unreadable list of pods"))
}

fn run(
  api: Api,
  proxy: Proxy,
  name: Name,
  command: Command,
) -> Result(Output, DriverError) {
  use pod <- result.try(find(api, pods, name, status.read_pod))
  use printed <- result.try(
    case status.state(pod, Some(Claim(deletion: status.NotDeleted))) {
      domain.Running ->
        api.exec(
          api,
          manifest.object_name(name),
          command,
          proxy: address(proxy),
          limit_ms: domain.seconds(command) * 1000 + spare_ms,
          limit_bytes: domain.output_limit + spare_bytes,
        )
        |> result.map_error(status.command_failure)
      domain.Absent | domain.Changing | domain.Stopped | domain.Broken ->
        Error(ports.NotRunning)
    },
  )
  let lost = status.command_failure(api.Lost)
  use text <- result.try(
    bit_array.to_string(printed) |> result.replace_error(lost),
  )
  domain.read_output(text) |> result.replace_error(lost)
}

/// A sandbox cannot look up names, so it gets the address. Without one it gets
/// the name: the command runs, and only its way out is closed.
fn address(proxy: Proxy) -> String {
  let host = ffi.ipv4(proxy.host) |> result.unwrap(proxy.host)
  host <> ":" <> int.to_string(proxy.port)
}

fn find(
  api: Api,
  kind: String,
  name: Name,
  read: fn(String) -> Result(a, json.DecodeError),
) -> Result(Option(a), DriverError) {
  let answer = api.get(api, path(kind, name))
  use answer <- result.try(expect(answer, [200, 404]))
  case answer.status {
    404 -> Ok(None)
    _ ->
      read(answer.body)
      |> result.map(Some)
      |> result.replace_error(ports.Refused("Kubernetes: unreadable " <> kind))
  }
}

/// A 409 means that another caller was faster.
fn create(api: Api, kind: String, object: Json) -> Result(Nil, DriverError) {
  api.create(api, kind, object)
  |> expect([200, 201, 202, 409])
  |> result.replace(Nil)
}

fn delete(api: Api, kind: String, name: Name) -> Result(Nil, DriverError) {
  api.delete(api, path(kind, name))
  |> expect([200, 202, 404])
  |> result.replace(Nil)
}

fn path(kind: String, name: Name) -> String {
  kind <> "/" <> manifest.object_name(name)
}

fn expect(
  answer: Result(Answer, Failure),
  statuses: List(Int),
) -> Result(Answer, DriverError) {
  use answer <- result.try(answer |> result.map_error(status.failure))
  case list.contains(statuses, answer.status) {
    True -> Ok(answer)
    False -> Error(status.refusal(answer))
  }
}

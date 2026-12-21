//// Driver for plain Docker through the Docker Engine API.

import gleam/erlang/process
import gleam/http.{type Method, Delete, Get, Post}
import gleam/http/request
import gleam/http/response.{type Response}
import gleam/httpc
import gleam/json
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import sandbox/docker/container.{type Found, type Settings}
import sandbox/domain.{type Name, type Specification}
import sandbox/ports.{
  type Driver, type DriverError, Driver, DriverRefused, DriverUnavailable,
  ImageMissing, NotReady,
}

/// The oldest version that Docker 29 still speaks.
const version = "/v1.44"

const timeout_ms = 20_000

const ready_checks = 100

const ready_pause_ms = 200

/// `address` is the HTTP address of the Docker Engine, for example
/// `http://127.0.0.1:2375`.
pub fn driver(address: String, settings: Settings) -> Driver {
  Driver(
    ensure: ensure(address, settings, _),
    remove: remove(address, _),
    state: fn(name) {
      use found <- result.map(inspect(address, name))
      case found {
        Some(found) -> container.state(found)
        None -> domain.Absent
      }
    },
  )
}

fn ensure(
  address: String,
  settings: Settings,
  specification: Specification,
) -> Result(String, DriverError) {
  let name = specification.name
  let wanted = Some(container.fingerprint(settings, specification))
  use found <- result.try(inspect(address, name))
  use _ <- result.try(case found {
    Some(found) if found.fingerprint == wanted -> Ok(Nil)
    // Left from another image or other limits.
    Some(_) -> {
      use _ <- result.try(remove(address, name))
      create(address, settings, specification)
    }
    None -> create(address, settings, specification)
  })
  use _ <- result.try(start(address, name))
  use _ <- result.map(wait(address, name, ready_checks))
  "http://" <> container.name(name) <> ":8080"
}

fn create(
  address: String,
  settings: Settings,
  specification: Specification,
) -> Result(Nil, DriverError) {
  let path = "/containers/create?name=" <> container.name(specification.name)
  let body = container.creation(settings, specification) |> json.to_string
  use response <- result.try(send(address, Post, path, body))
  case response.status {
    201 -> Ok(Nil)
    // Someone else created it a moment ago.
    409 -> Ok(Nil)
    404 -> Error(ImageMissing)
    _ -> refused("create", response)
  }
}

fn start(address: String, name: Name) -> Result(Nil, DriverError) {
  let path = "/containers/" <> container.name(name) <> "/start"
  use response <- result.try(send(address, Post, path, ""))
  case response.status {
    // 304: it already runs.
    204 | 304 -> Ok(Nil)
    _ -> refused("start", response)
  }
}

fn wait(address: String, name: Name, checks: Int) -> Result(Nil, DriverError) {
  use found <- result.try(inspect(address, name))
  case option.map(found, container.state) {
    Some(domain.Running) -> Ok(Nil)
    Some(domain.Starting) if checks > 0 -> {
      process.sleep(ready_pause_ms)
      wait(address, name, checks - 1)
    }
    _ -> Error(NotReady)
  }
}

fn remove(address: String, name: Name) -> Result(Nil, DriverError) {
  let path = "/containers/" <> container.name(name) <> "?force=true"
  use response <- result.try(send(address, Delete, path, ""))
  case response.status {
    // 404: not there. 409: another request is removing it.
    204 | 404 | 409 -> Ok(Nil)
    _ -> refused("remove", response)
  }
}

fn inspect(address: String, name: Name) -> Result(Option(Found), DriverError) {
  let path = "/containers/" <> container.name(name) <> "/json"
  use response <- result.try(send(address, Get, path, ""))
  case response.status {
    200 ->
      json.parse(response.body, container.found())
      |> result.map(Some)
      |> result.replace_error(DriverRefused("inspect: unreadable answer"))
    404 -> Ok(None)
    _ -> refused("inspect", response)
  }
}

fn send(
  address: String,
  method: Method,
  path: String,
  body: String,
) -> Result(Response(String), DriverError) {
  use request <- result.try(
    request.to(address <> version <> path)
    |> result.replace_error(DriverRefused("the address of Docker is not valid")),
  )
  request
  |> request.set_method(method)
  |> request.set_header("content-type", "application/json")
  |> request.set_body(body)
  |> httpc.dispatch(httpc.configure() |> httpc.timeout(timeout_ms), _)
  |> result.map_error(fn(error) {
    case error {
      httpc.FailedToConnect(..) | httpc.ResponseTimeout -> DriverUnavailable
      httpc.InvalidUtf8Response -> DriverRefused("the answer is not text")
    }
  })
}

fn refused(
  step: String,
  response: Response(String),
) -> Result(value, DriverError) {
  Error(DriverRefused(
    step <> ": " <> string.inspect(response.status) <> " " <> response.body,
  ))
}

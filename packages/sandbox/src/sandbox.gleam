//// Public entry of the sandbox module. Other packages import only this file.

import gleam/result
import sandbox/docker/container
import sandbox/docker/driver as docker_driver
import sandbox/domain
import sandbox/ports
import sandbox/sandbox_state/handler as sandbox_state
import sandbox/start_sandbox/handler as start_sandbox
import sandbox/stop_sandbox/handler as stop_sandbox

pub type Driver =
  ports.Driver

pub type Started {
  Started(address: String, token: String)
}

pub type State {
  Running
  Starting
  Absent
}

pub type Refusal {
  InvalidName
  /// The outcome is unknown. Every operation may be repeated.
  TryAgain
  ImageMissing
  NotReady
  Failed(detail: String)
}

/// Runs sandboxes on plain Docker. `address` is the HTTP address of its API.
pub fn docker(
  address address: String,
  image image: String,
  network network: String,
  memory_mb memory_mb: Int,
  cpus cpus: Int,
  processes processes: Int,
) -> Driver {
  let limits = domain.Limits(memory_mb:, cpus:, processes:)
  docker_driver.driver(address, container.Settings(image:, network:, limits:))
}

pub fn start(
  driver: Driver,
  secret secret: String,
  name name: String,
  keeps_work keeps_work: Bool,
) -> Result(Started, Refusal) {
  let command = start_sandbox.Command(name:, keeps_work:)
  case start_sandbox.handle(driver, secret, command) {
    Ok(started) -> Ok(Started(started.address, started.token))
    Error(start_sandbox.InvalidName) -> Error(InvalidName)
    Error(start_sandbox.Driver(error)) -> Error(refusal(error))
  }
}

pub fn stop(driver: Driver, name name: String) -> Result(Nil, Refusal) {
  use error <- result.map_error(stop_sandbox.handle(driver, name))
  case error {
    stop_sandbox.InvalidName -> InvalidName
    stop_sandbox.Driver(error) -> refusal(error)
  }
}

pub fn state(driver: Driver, name name: String) -> Result(State, Refusal) {
  case sandbox_state.handle(driver, name) {
    Ok(domain.Running) -> Ok(Running)
    Ok(domain.Starting) -> Ok(Starting)
    Ok(domain.Absent) -> Ok(Absent)
    Error(sandbox_state.InvalidName) -> Error(InvalidName)
    Error(sandbox_state.Driver(error)) -> Error(refusal(error))
  }
}

fn refusal(error: ports.DriverError) -> Refusal {
  case error {
    ports.DriverUnavailable -> TryAgain
    ports.ImageMissing -> ImageMissing
    ports.NotReady -> NotReady
    ports.DriverRefused(detail:) -> Failed(detail)
  }
}

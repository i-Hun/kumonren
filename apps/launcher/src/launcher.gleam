//// Starts sandboxes and runs commands in them. Only it may ask for one, from
//// the OpenShell gateway, which owns the Docker socket, or from Kubernetes. So
//// it offers little and takes no image, limit, path or network rule from a
//// caller. It copies what OpenShell refused to sandboxes into its own log.

import gleam/erlang/process
import gleam/otp/actor
import gleam/otp/static_supervisor as supervisor
import gleam/result
import gleam/string
import launcher/config.{type Config}
import launcher/denials
import launcher/router.{Context}
import mist
import sandbox
import wisp
import wisp/wisp_mist

/// Why the launcher did not start.
type StartFailure {
  InvalidConfig(config.ConfigError)
  NoDriver(sandbox.OpenShellFailure)
  NotSupervised(actor.StartError)
}

fn start_failure_to_string(failure: StartFailure) -> String {
  case failure {
    InvalidConfig(error) -> config.describe(error)
    NoDriver(failure) -> sandbox.openshell_failure_to_string(failure)
    NotSupervised(error) -> string.inspect(error)
  }
}

/// Serves until the process is killed. It panics when it cannot start.
pub fn main() -> Nil {
  wisp.configure_logger()
  let started =
    config.load() |> result.map_error(InvalidConfig) |> result.try(start)
  case started {
    Ok(Nil) -> process.sleep_forever()
    // The one allowed panic: the process must stop with an error status.
    Error(failure) ->
      panic as { "launcher did not start: " <> start_failure_to_string(failure) }
  }
}

fn start(config: Config) -> Result(Nil, StartFailure) {
  use driver <- result.try(driver(config) |> result.map_error(NoDriver))
  let #(driver, idle) =
    sandbox.stop_idle(
      driver,
      after_seconds: config.idle_seconds,
      report: log_idle,
    )
  let context =
    Context(
      start: sandbox.start(driver, _),
      stop: sandbox.stop(driver, _),
      remove: sandbox.remove(driver, _),
      state: sandbox.state(driver, _),
      run: fn(name, command, seconds) {
        sandbox.run(driver, name:, command:, seconds:)
      },
      token: config.token,
      hub_url: config.hub_url,
    )
  let http =
    wisp_mist.handler(router.handle(_, context), wisp.random_string(64))
    |> mist.new
    |> mist.bind(config.bind)
    |> mist.port(config.port)
  supervisor.new(supervisor.OneForOne)
  |> supervisor.add(idle)
  |> supervisor.add(mist.supervised(http))
  |> supervisor.add(denials.supervised(sandbox.denials(driver, _)))
  |> supervisor.start
  |> result.replace(Nil)
  |> result.map_error(NotSupervised)
}

fn log_idle(idle: sandbox.Idle) -> Nil {
  case idle {
    sandbox.IdleStopped(name:) ->
      wisp.log_info("sandbox " <> name <> " stopped: nobody used it")
    sandbox.IdleNotStopped(name:, refusal:) ->
      wisp.log_error(
        "idle sandbox " <> name <> " not stopped: " <> string.inspect(refusal),
      )
    sandbox.IdleUnknown(refusal:) ->
      wisp.log_error("idle sandboxes not stopped: " <> string.inspect(refusal))
  }
}

fn driver(config: Config) -> Result(sandbox.Driver, sandbox.OpenShellFailure) {
  let config.Config(image:, memory_mb:, cpus:, ..) = config
  case config.driver {
    config.OpenShell(host:, port:, certificates:, hosts:) ->
      sandbox.openshell(
        host:,
        port:,
        certificates:,
        image:,
        memory_mb:,
        cpus:,
        hosts:,
      )
    config.Kubernetes(
      host:,
      port:,
      account:,
      namespace:,
      disk_gb:,
      placement:,
      storage_class:,
      proxy_host:,
      proxy_port:,
    ) ->
      Ok(sandbox.kubernetes(
        host:,
        port:,
        account:,
        namespace:,
        image:,
        memory_mb:,
        cpus:,
        disk_gb:,
        placement:,
        storage_class:,
        proxy_host:,
        proxy_port:,
      ))
  }
}

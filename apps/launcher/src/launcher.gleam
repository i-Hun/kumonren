//// Starts sandboxes and runs commands in them. Only it may ask for one, from
//// the OpenShell gateway, which owns the Docker socket, or from Kubernetes. So
//// it offers little and takes no image, limit, path or network rule from a
//// caller.

import gleam/erlang/process
import gleam/otp/static_supervisor as supervisor
import gleam/result
import gleam/string
import launcher/config.{type Config}
import launcher/router.{Context}
import mist
import sandbox
import wisp
import wisp/wisp_mist

pub fn main() -> Nil {
  wisp.configure_logger()
  let started =
    config.load() |> result.map_error(config.describe) |> result.try(start)
  case started {
    Ok(Nil) -> process.sleep_forever()
    // The one allowed panic: the process must stop with an error status.
    Error(reason) -> panic as { "launcher did not start: " <> reason }
  }
}

fn start(config: Config) -> Result(Nil, String) {
  use driver <- result.try(driver(config))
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
    )
  let http =
    wisp_mist.handler(router.handle(_, context), wisp.random_string(64))
    |> mist.new
    |> mist.bind(config.bind)
    |> mist.port(config.port)
  supervisor.new(supervisor.OneForOne)
  |> supervisor.add(mist.supervised(http))
  |> supervisor.start
  |> result.replace(Nil)
  |> result.map_error(string.inspect)
}

fn driver(config: Config) -> Result(sandbox.Driver, String) {
  let config.Config(image:, memory_mb:, cpus:, ..) = config
  case config.driver {
    config.OpenShell(host:, port:, certificates:) ->
      sandbox.openshell(host:, port:, certificates:, image:, memory_mb:, cpus:)
    config.Kubernetes(
      host:,
      port:,
      account:,
      namespace:,
      disk_gb:,
      placement:,
      storage_class:,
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
      ))
  }
}

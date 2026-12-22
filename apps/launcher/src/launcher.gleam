//// Starts sandboxes and runs commands in them. It is the only client of the
//// OpenShell gateway, which owns the Docker socket, so it offers little and
//// takes no image, limit, path or network rule from a caller.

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
  use driver <- result.try(sandbox.openshell(
    host: config.openshell_host,
    port: config.openshell_port,
    certificates: config.openshell_certificates,
    image: config.image,
    memory_mb: config.memory_mb,
    cpus: config.cpus,
  ))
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

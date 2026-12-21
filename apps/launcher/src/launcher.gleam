//// Starts and stops sandboxes. The only service that can reach Docker, so it
//// offers three operations and takes no image, limit or path from a caller.

import gleam/erlang/process
import gleam/otp/static_supervisor as supervisor
import gleam/string
import launcher/config.{type Config}
import launcher/router.{Context}
import mist
import sandbox
import wisp
import wisp/wisp_mist

pub fn main() -> Nil {
  wisp.configure_logger()
  let started = case config.load() {
    Error(error) -> Error(config.describe(error))
    Ok(config) -> start(config)
  }
  case started {
    Ok(Nil) -> process.sleep_forever()
    // The one allowed panic: the process must stop with an error status.
    Error(reason) -> panic as { "launcher did not start: " <> reason }
  }
}

fn start(config: Config) -> Result(Nil, String) {
  let driver =
    sandbox.docker(
      address: config.docker_address,
      image: config.image,
      network: config.network,
      memory_mb: config.memory_mb,
      cpus: config.cpus,
      processes: config.processes,
    )
  let context =
    Context(
      start: fn(name, keeps_work) {
        sandbox.start(driver, secret: config.sandbox_secret, name:, keeps_work:)
      },
      stop: sandbox.stop(driver, _),
      state: sandbox.state(driver, _),
      token: config.token,
    )
  let http =
    wisp_mist.handler(router.handle(_, context), wisp.random_string(64))
    |> mist.new
    |> mist.bind(config.bind)
    |> mist.port(config.port)
  let tree =
    supervisor.new(supervisor.OneForOne)
    |> supervisor.add(mist.supervised(http))
    |> supervisor.start
  case tree {
    Ok(_) -> Ok(Nil)
    Error(error) -> Error(string.inspect(error))
  }
}

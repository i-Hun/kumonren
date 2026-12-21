//// Runs commands of the model inside a sandbox. This is the only service of
//// Kumoren that shares a container with untrusted code, so it holds no secret
//// except the token of its own sandbox and decides nothing.

import gleam/erlang/process
import gleam/otp/static_supervisor as supervisor
import gleam/string
import mist
import runner/config.{type Config}
import runner/router.{Context}
import runner/shell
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
    Error(reason) -> panic as { "runner did not start: " <> reason }
  }
}

fn start(config: Config) -> Result(Nil, String) {
  let context =
    Context(
      run: shell.run(config.script, config.directory, _),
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

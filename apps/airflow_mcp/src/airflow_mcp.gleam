//// An MCP server in front of an Airflow that nobody changes. The proxy of Airflow
//// sends one path to it, so it gets the cookies of whoever signed in there, and
//// works through the API of Airflow as that person (ADR-0082).

import airflow_mcp/airflow
import airflow_mcp/config.{type Config}
import airflow_mcp/router.{Context}
import airflow_mcp/session
import gleam/erlang/process
import gleam/otp/actor
import gleam/otp/static_supervisor as supervisor
import gleam/result
import gleam/string
import gleam/time/timestamp
import mist
import wisp
import wisp/wisp_mist

/// Why the server did not start.
type StartFailure {
  WrongSetting(config.ConfigError)
  NotSupervised(actor.StartError)
}

pub fn main() -> Nil {
  wisp.configure_logger()
  let started =
    config.load() |> result.map_error(WrongSetting) |> result.try(start)
  case started {
    Ok(Nil) -> process.sleep_forever()
    // The one allowed panic: the process must stop with an error status.
    Error(WrongSetting(error)) ->
      panic as { "airflow_mcp did not start: " <> config.describe(error) }
    Error(NotSupervised(error)) ->
      panic as { "airflow_mcp did not start: " <> string.inspect(error) }
  }
}

fn start(config: Config) -> Result(Nil, StartFailure) {
  let context =
    Context(
      site: airflow.Site(version: config.version, url: config.airflow_url),
      send: airflow.over_http,
      sealer: session.sealer(config.secret),
      now: fn() {
        timestamp.system_time()
        |> timestamp.to_unix_seconds_and_nanoseconds
        |> fn(time) { time.0 }
      },
      base_path: config.base_path,
      login_path: config.login_path,
      return_to: config.hub_url <> "/connections/callback/",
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
  |> result.map_error(NotSupervised)
}

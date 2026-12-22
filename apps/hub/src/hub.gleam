//// Composition root of the hub: reads the configuration, wires adapters into
//// modules and starts the supervision tree.

import gleam/erlang/process
import gleam/option.{Some}
import gleam/otp/static_supervisor as supervisor
import gleam/result
import gleam/string
import hub/config.{type Config}
import hub/context
import hub/reports
import hub/router
import hub/stop_closer
import hub/turn_events
import mist
import pog
import storage
import wisp
import wisp/wisp_mist

const pool_size = 10

pub fn main() -> Nil {
  wisp.configure_logger()
  let started = case config.load() {
    Error(error) -> Error(config.describe(error))
    Ok(config) -> start(config)
  }
  case started {
    Ok(Nil) -> process.sleep_forever()
    // The one allowed panic: the process must stop with an error status.
    Error(reason) -> panic as { "hub did not start: " <> reason }
  }
}

fn start(config: Config) -> Result(Nil, String) {
  let name = process.new_name("hub_database")
  case storage.pool(name, config.database_url, pool_size) {
    Error(storage.InvalidDatabaseUrl) -> Error("DATABASE_URL is not valid")
    Ok(pool) -> {
      let db = pog.named_connection(name)
      let context = context.build(db, config, Some(config.provider))
      let wisp =
        wisp_mist.handler(router.handle(_, context), wisp.random_string(64))
      let http =
        turn_events.handler(wisp, context)
        |> mist.new
        |> mist.bind(config.bind)
        |> mist.port(config.port)
      let tree =
        supervisor.new(supervisor.RestForOne)
        |> supervisor.add(pog.supervised(pool))
        |> supervisor.add(stop_closer.supervised(context.turns))
        |> supervisor.add(mist.supervised(http))
        |> supervisor.start
      case tree {
        Ok(_) ->
          context.set_budget(db, config)
          |> result.map_error(fn(refusal) {
            "budget: " <> string.inspect(refusal)
          })
          |> result.try(fn(_) {
            reports.load(context.documents, config.report_files)
          })
        Error(error) -> Error(string.inspect(error))
      }
    }
  }
}

//// The port of the hub for its operator and its probes: what it serves there
//// and what is counted for it. Without the variable nothing listens.

import ffi
import gleam/erlang/process
import gleam/io
import gleam/option.{type Option, None, Some}
import gleam/otp/static_supervisor as supervisor
import gleam/result
import hub/access
import hub/config.{type Config}
import hub/context.{type Context}
import hub/observe
import hub/schema
import metrics.{type Tally}
import pog
import sessions
import storage

pub type OperatorPort {
  OperatorPort(port: Option(Int), tally: Tally)
}

/// `get` gives the value of a variable, or none when it is not set.
pub fn read(
  get: fn(String) -> Option(String),
) -> Result(OperatorPort, metrics.PortError) {
  use port <- result.map(metrics.port(get("KUMONREN_METRICS_PORT")))
  OperatorPort(port:, tally: metrics.tally())
}

/// The context that counts the failed requests to the model.
pub fn counting(context: Context, operator: OperatorPort) -> Context {
  context.Context(..context, model_failed: fn(error, times) {
    observe.count(operator.tally, error, times)
  })
}

/// One for a scrape and one for the probe of readiness.
const connections = 2

/// What the port asks the database with. It is apart from the pool of the
/// requests, so that the port never waits behind them and says soon that the
/// database is gone.
pub type Probes {
  Probes(port: Int, pool: pog.Config, database: pog.Connection)
}

/// None when nothing listens: then no connection is made for it either.
pub fn probes(
  operator: OperatorPort,
  database_url: String,
) -> Result(Option(Probes), storage.PoolError) {
  case operator.port {
    None -> Ok(None)
    Some(port) -> {
      let name = process.new_name("hub_probe_database")
      use pool <- result.map(storage.fail_fast_pool(
        name,
        database_url,
        connections,
      ))
      Some(Probes(port:, pool:, database: pog.named_connection(name)))
    }
  }
}

pub fn listen(
  tree: supervisor.Builder,
  operator: OperatorPort,
  probes: Option(Probes),
  context: Context,
  config: Config,
) -> supervisor.Builder {
  case probes {
    Some(Probes(port:, pool:, database:)) ->
      tree
      |> supervisor.add(pog.supervised(pool))
      |> supervisor.add(
        metrics.listener(
          bind: config.bind,
          port:,
          collect: fn() {
            observe.families(
              database,
              account: context.account,
              period: context.period,
              sandboxes: case access.sandbox(context) {
                Some(_) -> sessions.with_sandboxes
                None -> sessions.without_sandboxes
              },
              turns_per_person: config.turns_per_person,
              counted: metrics.read(operator.tally),
            )
          },
          ready: fn() {
            schema.ready(database, ended: fn(why) {
              // The logger would not write it before the hub halts.
              io.println_error("hub stops: " <> why)
              ffi.halt(1)
            })
          },
        ),
      )
    None -> tree
  }
}

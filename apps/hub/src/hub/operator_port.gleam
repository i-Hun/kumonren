//// The port of the hub for its operator and its probes: what it serves there
//// and what is counted for it. Without the variable nothing listens.

import gleam/option.{type Option, None, Some}
import gleam/otp/static_supervisor as supervisor
import gleam/result
import hub/access
import hub/config.{type Config}
import hub/context.{type Context}
import hub/observe
import metrics.{type Tally}
import sessions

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

pub fn listen(
  tree: supervisor.Builder,
  operator: OperatorPort,
  context: Context,
  config: Config,
) -> supervisor.Builder {
  case operator.port {
    Some(port) ->
      supervisor.add(
        tree,
        metrics.listener(
          bind: config.bind,
          port:,
          collect: fn() {
            observe.families(
              context.db,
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
          ready: fn() { observe.ready(context.db) },
        ),
      )
    None -> tree
  }
}

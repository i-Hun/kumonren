//// What the launcher knows about the ways out of its sandboxes, as the rules of
//// a gate: who calls, which hosts the operations of a sandbox allow now, and
//// where it is written down. The gate is in this process on Kubernetes and asks
//// over `launcher/gate_rules` on Docker.

import gleam/option.{None, Some}
import gleam/otp/static_supervisor as supervisor
import launcher/config.{type Config}
import launcher/hosts
import launcher/report
import launcher/reports
import launcher/rule
import sandbox
import wisp

/// The three kinds of what is told.
pub type Queues {
  Queues(refused: reports.Queue, passed: reports.Queue, missed: reports.Queue)
}

pub fn queues() -> Queues {
  Queues(reports.new(), reports.new(), reports.new())
}

pub fn rules(
  driver: sandbox.Driver,
  ceiling: List(sandbox.Host),
  book: hosts.Book,
  queues: Queues,
) -> rule.Rules {
  rule.Rules(
    caller: fn(address) {
      case sandbox.at(driver, address:) {
        Ok(Some(name)) -> Ok(name)
        Ok(None) | Error(_) -> {
          wisp.log_warning("proxy: unknown caller " <> address)
          Error(rule.UnknownCaller)
        }
      }
    },
    way: fn(name, host) {
      case hosts.current(book, name) {
        Ok(allowed) -> way(ceiling, allowed, host)
        // One that no operation has named since the start has no list.
        Error(hosts.NoOperation) -> rule.Closed
      }
    },
    told: fn(outcome, name, host) {
      let queue = case outcome {
        rule.Refused -> queues.refused
        rule.Passed -> queues.passed
        rule.Missed -> queues.missed
      }
      reports.add(queue, name, host, host)
    },
  )
}

pub fn way(
  ceiling: List(sandbox.Host),
  allowed: hosts.Allowed,
  host: String,
) -> rule.Way {
  case
    sandbox.may_reach(ceiling, allowed, host),
    sandbox.may_be_private(ceiling, host)
  {
    True, True -> rule.Private
    True, False -> rule.Public
    False, _ -> rule.Closed
  }
}

/// Writes down what was told. The hub hears of the first two.
pub fn supervised(
  tree: supervisor.Builder,
  config: Config,
  queues: Queues,
) -> supervisor.Builder {
  let loud = reports.Write(wisp.log_warning, warning: wisp.log_warning)
  let quiet = reports.Write(wisp.log_info, warning: wisp.log_warning)
  tree
  |> supervisor.add(reports.supervised(
    queues.refused,
    reports.hourly("denied"),
    fn(name, host) { report.refused(config.hub_url, config.token, name, host) },
    loud,
  ))
  |> supervisor.add(reports.supervised(
    queues.passed,
    reports.hourly("reached"),
    fn(name, host) { report.passed(config.hub_url, config.token, name, host) },
    quiet,
  ))
  // For the operator only: nobody decided anything.
  |> supervisor.add(reports.supervised(
    queues.missed,
    reports.hourly("not reached"),
    fn(_, _) { Ok(Nil) },
    loud,
  ))
}

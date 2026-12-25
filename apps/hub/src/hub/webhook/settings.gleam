//// The settings of the notifications for programs (ADR-0067). `hub/config` reads
//// the environment and calls this with its reader.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/company.{type Problem, Invalid, Missing}
import webhooks

const hosts_name = "KUMONREN_WEBHOOK_HOSTS"

const secret_name = "KUMONREN_WEBHOOK_SECRET"

const secret_minimum = 32

/// No hosts mean no notifications, and hosts without a secret stop the start. An
/// empty value counts as not set, because Compose passes those.
/// `others` are the secrets that this one may not repeat.
pub fn read(
  get: fn(String) -> Option(String),
  others: List(String),
) -> Result(Option(webhooks.Settings), Problem) {
  let value = fn(name) { get(name) |> option.unwrap("") }
  case value(hosts_name), value(secret_name) {
    "", _ -> Ok(None)
    _, "" -> Error(Missing(secret_name))
    hosts, secret -> {
      let short = string.length(secret) < secret_minimum
      case webhooks.read_hosts(hosts), short || list.contains(others, secret) {
        Error(_), _ | Ok([]), _ -> Error(Invalid(hosts_name))
        Ok(_), True -> Error(Invalid(secret_name))
        Ok(hosts), False -> Ok(Some(webhooks.Settings(hosts:, secret:)))
      }
    }
  }
}

/// The secret from which the hub derives that of each trigger that takes events
/// of other programs (ADR-0094). The same one signs the notifications; no hosts
/// are needed. None: no events.
pub fn event_secret(
  get: fn(String) -> Option(String),
  others: List(String),
) -> Result(Option(String), Problem) {
  case get(secret_name) |> option.unwrap("") {
    "" -> Ok(None)
    secret -> {
      let short = string.length(secret) < secret_minimum
      case short || list.contains(others, secret) {
        True -> Error(Invalid(secret_name))
        False -> Ok(Some(secret))
      }
    }
  }
}

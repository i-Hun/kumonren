//// The settings of the notifications for programs (ADR-0067). `hub/config` reads
//// the environment and calls this with its reader.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/company.{type Problem, Invalid, Missing}
import webhooks

const hosts_name = "KUMOREN_WEBHOOK_HOSTS"

const secret_name = "KUMOREN_WEBHOOK_SECRET"

const secret_minimum = 32

/// No hosts mean no notifications, and hosts without a secret stop the start. An
/// empty value counts as not set, because Compose passes those.
/// `others` are the secrets that this one may not repeat.
pub fn read(
  get: fn(String) -> Result(String, Nil),
  others: List(String),
) -> Result(Option(webhooks.Settings), Problem) {
  let value = fn(name) { get(name) |> result.unwrap("") }
  case value(hosts_name), value(secret_name) {
    "", _ -> Ok(None)
    _, "" -> Error(Missing(secret_name))
    hosts, secret -> {
      let short = string.length(secret) < secret_minimum
      case webhooks.read_hosts(hosts), short || list.contains(others, secret) {
        Error(Nil), _ | Ok([]), _ -> Error(Invalid(hosts_name))
        Ok(_), True -> Error(Invalid(secret_name))
        Ok(hosts), False -> Ok(Some(webhooks.Settings(hosts:, secret:)))
      }
    }
  }
}

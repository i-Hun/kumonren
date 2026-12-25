//// The settings of the notifications for programs.

import gleam/dict
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/config.{Invalid, Missing}
import hub/support
import webhooks

const hosts = "KUMONREN_WEBHOOK_HOSTS"

const secret = "KUMONREN_WEBHOOK_SECRET"

fn read(
  more: List(#(String, String)),
) -> Result(Option(webhooks.Settings), config.ConfigError) {
  let values = dict.from_list(list.append(support.settings(), more))
  case config.read(fn(name) { dict.get(values, name) |> option.from_result }) {
    Ok(config) -> Ok(config.webhooks)
    Error(error) -> Error(error)
  }
}

pub fn hosts_need_a_secret_test() -> Nil {
  let good = string.repeat("w", 32)
  assert read([]) == Ok(None)
  // Compose passes an unset variable as an empty one.
  assert read([#(hosts, ""), #(secret, "")]) == Ok(None)
  assert read([#(hosts, "hooks.example.com")]) == Error(Missing(secret))
  assert read([#(secret, good)]) == Ok(None)
  let assert Ok(Some(settings)) =
    read([#(hosts, "hooks.example.com"), #(secret, good)])
  assert settings.secret == good
  list.each([",", "https://hooks.example.com", "*"], fn(value) {
    assert read([#(hosts, value), #(secret, good)]) == Error(Invalid(hosts))
  })
  // Whoever holds one of the other secrets must not sign notifications.
  list.each(["short", support.engine_token], fn(value) {
    assert read([#(hosts, "hooks.example.com"), #(secret, value)])
      == Error(Invalid(secret))
  })
}

/// The same secret without hosts lets triggers take events (ADR-0094).
pub fn events_need_the_secret_alone_test() -> Nil {
  let good = string.repeat("w", 32)
  let events = fn(more) {
    let values = dict.from_list(list.append(support.settings(), more))
    case
      config.read(fn(name) { dict.get(values, name) |> option.from_result })
    {
      Ok(config) -> Ok(config.event_secret)
      Error(error) -> Error(error)
    }
  }
  assert events([]) == Ok(None)
  assert events([#(secret, "")]) == Ok(None)
  assert events([#(secret, good)]) == Ok(Some(good))
  list.each(["short", support.engine_token], fn(value) {
    assert events([#(secret, value)]) == Error(Invalid(secret))
  })
}

//// The environment of a personal installation: what its person stored in the
//// web UI stands over it. `hub/config` alone reads the environment itself.

import gleam/dict.{type Dict}
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/config.{type Config, type ConfigError}
import hub/gateway
import hub/langfuse_settings
import hub/setup_vault
import installation
import pog
import storage
import wisp

type Get =
  fn(String) -> Option(String)

/// Settings are kept only for the one local person, without company sign-in.
pub fn enabled(get: Get) -> Bool {
  get("KUMONREN_MODEL_SETUP") == Some("ui")
  && option.unwrap(get("KUMONREN_OIDC_ISSUER"), "") == ""
}

pub fn over(values: Dict(String, String), get: Get) -> Get {
  fn(name) {
    case dict.get(values, name) {
      Ok(value) -> Some(value)
      Error(Nil) -> get(name)
    }
  }
}

/// A valid generic receiver takes precedence over a Langfuse destination saved
/// in the vault. Keep explicit blanks and the rest of the vault, and leave raw
/// environment conflicts for config validation.
pub fn effective(values: Dict(String, String), get: Get) -> Get {
  let stored_langfuse =
    list.all(langfuse_settings.names, fn(name) {
      case dict.get(values, name) {
        Ok(value) -> value != ""
        Error(Nil) -> False
      }
    })
  let values = case stored_langfuse {
    False -> values
    True ->
      case gateway.url(get(config.generic_traces_url_name)) {
        Ok(Some(_)) -> dict.drop(values, langfuse_settings.names)
        Ok(None) | Error(gateway.NotAReceiver(_)) -> values
      }
  }
  over(paired(values) |> whole(get) |> limited(get), get)
}

pub const budget_name = "KUMONREN_BUDGET_MICRO"

pub const turn_limit = "KUMONREN_TURN_LIMIT_MICRO"

/// The amounts that the setup may only lower where the environment has them.
pub const ceilings = [budget_name, turn_limit]

/// The most that a person may set as this amount here.
pub fn ceiling(get: Get, name: String) -> Option(Int) {
  get(name) |> option.then(amount)
}

fn amount(text: String) -> Option(Int) {
  int.parse(text) |> option.from_result
}

/// A limit that the environment has holds over a stored one: of an amount the
/// lower is used, and the number of requests has no field here. An empty turn
/// limit is none. An empty budget is a mistake that the start tells.
fn limited(values: Dict(String, String), get: Get) -> Dict(String, String) {
  use name, value <- dict.filter(values)
  case name, get(name) {
    "KUMONREN_TURN_REQUEST_LIMIT", Some(_) -> False
    _, Some(text) if text != "" || name != turn_limit ->
      case list.contains(ceilings, name), amount(value), ceiling(get, name) {
        True, Some(stored), Some(limit) -> stored < limit
        True, _, _ -> False
        False, _, _ -> True
      }
    _, _ -> True
  }
}

/// A save leaves what was not typed to the environment. When that goes from
/// there, the stored rest of its service would be a part that no start and no
/// save accepts, so it waits until the environment has the service again. A
/// turn limit is no such part: a model is whole without one.
fn whole(values: Dict(String, String), get: Get) -> Dict(String, String) {
  use values, names <- list.fold(installation.services, values)
  let needed = list.filter(names, fn(name) { name != turn_limit })
  let set =
    list.filter(needed, fn(name) {
      option.unwrap(over(values, get)(name), "") != ""
    })
  case set == [] || set == needed {
    True -> values
    False -> dict.drop(values, names)
  }
}

/// Each address and the secret that is saved with it.
const pairs = [
  #("KUMONREN_MATTERMOST_URL", "KUMONREN_MATTERMOST_TOKEN"),
  #("KUMONREN_MODEL_URL", "KUMONREN_MODEL_KEY"),
  #("KUMONREN_SPEECH_URL", "KUMONREN_SPEECH_KEY"),
  #("KUMONREN_TRANSCRIPTION_URL", "KUMONREN_TRANSCRIPTION_KEY"),
  #(langfuse_settings.url_name, langfuse_settings.secret_key_name),
]

/// An address saved without its secret is left from when the secret of the
/// environment went to it. Both may have changed there since, so both are read
/// from there.
fn paired(values: Dict(String, String)) -> Dict(String, String) {
  use values, #(address, secret) <- list.fold(pairs, values)
  case dict.get(values, address), dict.has_key(values, secret) {
    Ok(url), False if url != "" -> dict.delete(values, address)
    _, _ -> values
  }
}

/// The environment as a command of the operator reads it: what a personal
/// installation stored stands over it, as far as it is read.
pub fn in_effect(database: pog.Connection) -> Get {
  use get <- config.command_setting
  let stored = fn() {
    use seals <- result.try(result.replace_error(setup_vault.seals(get), Nil))
    result.replace_error(installation.load(database, seals), Nil)
  }
  case enabled(get), stored() {
    True, Ok(stored) -> effective(stored.values, get)
    _, _ -> get
  }
}

/// The settings of the hub at its start. With stored values that cannot be
/// used it starts with the environment alone and logs why.
pub fn load() -> Result(Config, ConfigError) {
  use get <- result.try(config.settings())
  case enabled(get), get("DATABASE_URL") {
    True, Some(url) -> load_stored(get, url)
    _, _ -> config.read(get)
  }
}

/// After a restart of the computer the database may come up after the hub.
const attempts = 30

fn load_stored(get: Get, url: String) -> Result(Config, ConfigError) {
  case connect(url) {
    Error(Unreached) -> without(get, "the database is not reached")
    Ok(#(database, stop)) -> {
      let outcome = case setup_vault.seals(get) {
        Error(setup_vault.NoVault) ->
          without(get, "KUMONREN_MCP_SECRET opens no vault")
        Ok(seals) -> apply(get, database, seals, attempts)
      }
      stop()
      outcome
    }
  }
}

fn apply(
  get: Get,
  database: pog.Connection,
  seals: installation.Seals,
  left: Int,
) -> Result(Config, ConfigError) {
  case installation.load(database, seals) {
    Error(installation.Unavailable) if left > 1 -> {
      process.sleep(1000)
      apply(get, database, seals, left - 1)
    }
    Error(installation.Unavailable)
    | Error(installation.Changed)
    | Error(installation.Broken(_))
    | Error(installation.NotSealed)
    | Error(installation.NotAllowed(_)) -> without(get, "they are not read")
    Ok(stored) -> {
      // Each has the value of the environment until it is stored again.
      list.each(stored.closed, fn(name) {
        wisp.log_error(
          "stored setting "
          <> name
          <> " is not used: another secret sealed it, or its row was changed",
        )
      })
      use_stored(get, stored.values, fn() {
        case installation.mark_applied(database, stored.revision) {
          Ok(Nil) -> Nil
          Error(failure) ->
            wisp.log_error(
              "stored settings: not marked applied: " <> string.inspect(failure),
            )
        }
      })
    }
  }
}

/// Uses a stored revision only if all its settings work with the environment.
pub fn use_stored(
  get: Get,
  values: Dict(String, String),
  mark_applied: fn() -> Nil,
) -> Result(Config, ConfigError) {
  case config.read(effective(values, get)) {
    Error(error) -> without(get, config.describe(error))
    Ok(found) -> {
      mark_applied()
      Ok(config.Config(..found, setting: get))
    }
  }
}

fn without(get: Get, why: String) -> Result(Config, ConfigError) {
  wisp.log_error("stored settings are not used: " <> why)
  config.read(get)
}

type Unreached {
  Unreached
}

/// One connection for the start, closed again.
fn connect(url: String) -> Result(#(pog.Connection, fn() -> Nil), Unreached) {
  let name = process.new_name("setup_database")
  use pool <- result.try(
    storage.pool(name, url, 1) |> result.replace_error(Unreached),
  )
  use started <- result.map(pog.start(pool) |> result.replace_error(Unreached))
  #(started.data, fn() { process.send_exit(started.pid) })
}

//// What the person wants to store, and whether the hub would start with it. The
//// validators of `hub/config` are the only rules.

import gleam/dict.{type Dict}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/config.{type Config}
import hub/setup/environment
import hub/setup/media_settings
import installation
import secret_store

type Get =
  fn(String) -> Option(String)

/// Candidate settings of a model. What is `None` stays or gets its default.
pub type Model {
  Model(
    url: String,
    model: String,
    key: Option(String),
    profile: Option(String),
    /// A `None` takes the number away, where the hub can do without it.
    numbers: List(#(String, Option(Int))),
  )
}

pub type Chat {
  /// None of the chats.
  AllOff
  /// Not the chat that has these settings.
  Off(names: List(String))
  Mattermost(url: String, token: Option(String))
  Slack(app_token: Option(String), bot_token: Option(String))
  Telegram(token: Option(String))
  /// The chat in place of every other, which is what a write meant while the
  /// hub had one chat.
  Alone(Chat)
}

/// The setting that is wrong. Its value is not told.
pub type Invalid {
  Invalid(name: String)
}

/// The names to store and those whose stored value goes, and the settings of
/// the hub with them.
pub type Draft {
  Draft(values: List(#(String, String)), replaced: List(String), config: Config)
}

/// The numbers of the API by their settings, with what stands without a value.
/// The hub can do without the one that has nothing there.
pub const numbers = [
  #("context_tokens", "KUMONREN_CONTEXT_TOKENS", Some(128_000)),
  #("max_output_tokens", "KUMONREN_MAX_OUTPUT_TOKENS", Some(8000)),
  #("timeout_seconds", "KUMONREN_MODEL_TIMEOUT_SECONDS", Some(180)),
  #("input_price", "KUMONREN_INPUT_PRICE", Some(1_000_000)),
  #("output_price", "KUMONREN_OUTPUT_PRICE", Some(1_000_000)),
  #("budget_micro", "KUMONREN_BUDGET_MICRO", Some(20_000_000)),
  #("turn_limit_micro", "KUMONREN_TURN_LIMIT_MICRO", None),
]

const prices = ["input_price", "output_price"]

/// `get` is what is in effect now, `inherited` what the environment has of it.
pub fn model(
  get: Get,
  inherited: Get,
  stored: Dict(String, String),
  wanted: Model,
) -> Result(Draft, Invalid) {
  let current = fn(name, default) { option.unwrap(get(name), default) }
  use url <- result.try(filled(wanted.url, "KUMONREN_MODEL_URL"))
  use model <- result.try(filled(wanted.model, "KUMONREN_MODEL"))
  // A key that is not typed never goes to a new address. One of the
  // environment goes only where the environment says, and no saved address or
  // key that does not open stays beside it: both may change there.
  use #(key, replaced) <- result.try(case wanted.key {
    Some(key) if key != "" -> Ok(#([#("KUMONREN_MODEL_KEY", key)], []))
    _ -> {
      let same = get("KUMONREN_MODEL_URL") == Some(url)
      let named =
        option.map(inherited("KUMONREN_MODEL_URL"), string.trim) == Some(url)
      case same, dict.has_key(stored, "KUMONREN_MODEL_KEY") {
        True, True -> Ok(#([], []))
        True, False if named ->
          Ok(#([], ["KUMONREN_MODEL_URL", "KUMONREN_MODEL_KEY"]))
        _, _ -> Error(Invalid("KUMONREN_MODEL_KEY"))
      }
    }
  })
  // A price is never guessed: without one only the connected model keeps its,
  // and only both, so a stored price never stands beside a typed one.
  let typed = list.any(prices, fn(field) { has(wanted.numbers, field) })
  let connected =
    get("KUMONREN_MODEL_URL") == Some(url)
    && get("KUMONREN_MODEL") == Some(model)
    && get("KUMONREN_PRICE_VERSION") != Some("unset-1")
  use numbers <- result.try(
    list.try_map(numbers, fn(number) {
      let #(field, name, default) = number
      let default = option.map(default, int.to_string) |> option.unwrap("")
      case list.key_find(wanted.numbers, field) {
        Ok(Some(given)) -> Ok(#(name, int.to_string(given)))
        Ok(None) if default == "" -> Ok(#(name, ""))
        Ok(None) | Error(Nil) ->
          case list.contains(prices, field) {
            False -> Ok(#(name, current(name, default)))
            True ->
              case connected && !typed, get(name) {
                True, Some(price) -> Ok(#(name, price))
                _, _ -> Error(Invalid(name))
              }
          }
      }
    }),
  )
  let of = fn(name) { list.key_find(numbers, name) |> result.unwrap("") }
  // Another price is another version of it.
  let price_version =
    "setup-"
    <> of("KUMONREN_INPUT_PRICE")
    <> "-"
    <> of("KUMONREN_OUTPUT_PRICE")
    <> "-"
    <> of("KUMONREN_MAX_OUTPUT_TOKENS")
  // The budget of the environment is not stored, so a change there arrives.
  use replaced <- result.try(
    list.try_fold(environment.ceilings, replaced, fn(replaced, name) {
      case environment.ceiling(inherited, name), int.parse(of(name)) {
        None, _ -> Ok(replaced)
        Some(limit), Ok(given)
          if given == limit && name == environment.budget_name
        -> Ok([name, ..replaced])
        Some(limit), Ok(given) if given <= limit -> Ok(replaced)
        Some(_), _ -> Error(Invalid(name))
      }
    }),
  )
  // A turn limit that nobody typed stays as it is stored. It may be above that
  // of the environment, and holds again when that one goes.
  let typed = list.any(wanted.numbers, fn(one) { one.0 == "turn_limit_micro" })
  let numbers =
    list.filter(numbers, fn(one) { typed || one.0 != environment.turn_limit })
  let values =
    list.flatten([
      [
        #("KUMONREN_MODEL", model),
        #("KUMONREN_MODEL_URL", url),
        #(
          "KUMONREN_MODEL_PROFILE",
          option.unwrap(
            wanted.profile,
            current("KUMONREN_MODEL_PROFILE", "guided"),
          ),
        ),
        #("KUMONREN_PRICE_VERSION", price_version),
        #(
          "KUMONREN_TURN_REQUEST_LIMIT",
          current("KUMONREN_TURN_REQUEST_LIMIT", "1000"),
        ),
      ],
      key,
      numbers,
    ])
  use draft <- result.map(valid(get, values))
  let values =
    list.filter(draft.values, fn(value) { !list.contains(replaced, value.0) })
  Draft(..draft, values:, replaced:)
}

fn has(numbers: List(#(String, Option(Int))), field: String) -> Bool {
  list.any(numbers, fn(number) { number.0 == field && number.1 != None })
}

fn chat_names() -> List(String) {
  list.flatten([
    installation.mattermost_names,
    installation.slack_names,
    installation.telegram_names,
  ])
}

/// What a write does: the settings it gives, `None` for a credential that keeps
/// coming from where it came, and the names whose stored value goes.
type Change {
  Change(chosen: List(#(String, Option(String))), replaced: List(String))
}

/// Changes one chat, and with `Alone` turns the others off. One that is off is
/// stored as empty, so a chat of the environment is off too. A credential that
/// the person did not type is not stored: it keeps coming from where it came, so
/// a change there still arrives. `get` reads what is in effect, `environment`
/// without what `stored` holds.
pub fn chat(
  get: Get,
  environment: Get,
  stored: Dict(String, String),
  wanted: Chat,
) -> Result(Draft, Invalid) {
  use Change(chosen:, replaced:) <- result.try(changed(
    get,
    environment,
    stored,
    wanted,
  ))
  let values =
    list.filter_map(chosen, fn(entry) {
      case entry.1 {
        Some(value) -> Ok(#(entry.0, value))
        None -> Error(Nil)
      }
    })
  // One that comes from the environment may have a stored value that does not
  // open.
  let replaced =
    list.filter_map(chosen, fn(entry) {
      case entry.1 == None && !dict.has_key(stored, entry.0) {
        True -> Ok(entry.0)
        False -> Error(Nil)
      }
    })
    |> list.append(replaced, _)
    |> list.unique
  replacing(get, environment, values, replaced)
}

/// What is checked is what will be in effect: a value that goes is gone.
fn replacing(
  get: Get,
  environment: Get,
  values: List(#(String, String)),
  replaced: List(String),
) -> Result(Draft, Invalid) {
  let kept_after = fn(name) {
    case list.contains(replaced, name) {
      True -> environment(name)
      False -> get(name)
    }
  }
  use draft <- result.map(valid(kept_after, values))
  Draft(..draft, replaced:)
}

fn changed(
  get: Get,
  environment: Get,
  stored: Dict(String, String),
  wanted: Chat,
) -> Result(Change, Invalid) {
  let kept = fn(given: Option(String), name, may_keep) {
    case given, get(name) {
      Some(value), _ if value != "" -> Ok(#(name, Some(value)))
      _, Some(value) if value != "" && may_keep -> Ok(#(name, None))
      _, _ -> Error(Invalid(name))
    }
  }
  let off = list.map(_, fn(name) { #(name, Some("")) })
  case wanted {
    Alone(one) -> {
      use change <- result.map(changed(get, environment, stored, one))
      let others =
        list.filter(chat_names(), fn(name) {
          result.is_error(list.key_find(change.chosen, name))
        })
      Change(..change, chosen: list.append(change.chosen, off(others)))
    }
    AllOff -> Ok(Change(off(chat_names()), []))
    Off(names:) -> Ok(Change(off(names), []))
    Mattermost(url:, token: typed) -> {
      use url <- result.try(filled(url, "KUMONREN_MATTERMOST_URL"))
      // A token of the environment goes only where the environment says. A
      // saved address would stay when both change there.
      use replaced <- result.try(
        case
          option.unwrap(typed, "") == ""
          && !dict.has_key(stored, "KUMONREN_MATTERMOST_TOKEN")
        {
          False -> Ok([])
          True ->
            case
              option.map(environment("KUMONREN_MATTERMOST_URL"), string.trim)
              == Some(url)
            {
              True -> Ok(["KUMONREN_MATTERMOST_URL"])
              False -> Error(Invalid("KUMONREN_MATTERMOST_TOKEN"))
            }
        },
      )
      let same = get("KUMONREN_MATTERMOST_URL") == Some(url)
      use token <- result.map(kept(typed, "KUMONREN_MATTERMOST_TOKEN", same))
      let url = case replaced {
        [] -> Some(url)
        _ -> None
      }
      Change([#("KUMONREN_MATTERMOST_URL", url), token], replaced)
    }
    Slack(app_token:, bot_token:) -> {
      use app <- result.try(kept(app_token, "KUMONREN_SLACK_APP_TOKEN", True))
      use bot <- result.map(kept(bot_token, "KUMONREN_SLACK_BOT_TOKEN", True))
      Change([app, bot], [])
    }
    Telegram(token:) -> {
      use token <- result.map(kept(token, "KUMONREN_TELEGRAM_TOKEN", True))
      Change([token], [])
    }
  }
}

pub fn media(
  get: Get,
  environment: Get,
  stored: Dict(String, String),
  wanted: media_settings.Choice,
) -> Result(Draft, Invalid) {
  use #(values, replaced) <- result.try(
    media_settings.settings(environment, get, stored, wanted)
    |> result.map_error(fn(error) { Invalid(error.setting) }),
  )
  replacing(get, environment, values, replaced)
}

fn filled(value: String, name: String) -> Result(String, Invalid) {
  case string.trim(value) {
    "" -> Error(Invalid(name))
    value -> Ok(value)
  }
}

fn valid(get: Get, values: List(#(String, String))) -> Result(Draft, Invalid) {
  case config.read(environment.over(dict.from_list(values), get)) {
    Ok(found) -> Ok(Draft(values:, replaced: [], config: found))
    Error(config.Missing(name))
    | Error(config.Invalid(name))
    | Error(config.Served(name))
    | Error(config.TooLow(name, _))
    | Error(config.NotRead(secret_store.NotRead(name:, ..))) ->
      Error(Invalid(name))
    Error(config.TraceDestinationConflict) ->
      Error(Invalid(config.generic_traces_url_name))
  }
}

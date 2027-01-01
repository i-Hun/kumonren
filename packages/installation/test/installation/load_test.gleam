import gleam/dict
import gleam/list
import gleam/string
import installation/domain.{Row}
import installation/load/handler
import installation/ports.{type Seals, Seals}

fn seals() -> Seals {
  Seals(seal: fn(_, value) { Ok(value) }, open: fn(_, value) {
    case value {
      "sealed" -> Ok("sk-1")
      _ -> Error(ports.Unsealable)
    }
  })
}

pub fn sealed_values_are_opened_test() -> Nil {
  let rows = [
    Row("KUMONREN_MODEL", "m", False),
    Row("KUMONREN_MODEL_KEY", "sealed", True),
  ]
  let #(values, closed) = handler.opened_values(seals(), rows)
  assert closed == []
  assert values
    == dict.from_list([
      #("KUMONREN_MODEL", "m"),
      #("KUMONREN_MODEL_KEY", "sk-1"),
    ])
}

/// The names of each service, its secrets first.
const services = [
  #(["KUMONREN_MODEL_KEY"], [
    "KUMONREN_MODEL", "KUMONREN_MODEL_URL", "KUMONREN_MODEL_PROFILE",
    "KUMONREN_CONTEXT_TOKENS", "KUMONREN_MAX_OUTPUT_TOKENS",
    "KUMONREN_MODEL_TIMEOUT_SECONDS", "KUMONREN_PRICE_VERSION",
    "KUMONREN_INPUT_PRICE", "KUMONREN_OUTPUT_PRICE", "KUMONREN_BUDGET_MICRO",
    "KUMONREN_TURN_LIMIT_MICRO", "KUMONREN_TURN_REQUEST_LIMIT",
  ]),
  #(["KUMONREN_MATTERMOST_TOKEN"], ["KUMONREN_MATTERMOST_URL"]),
  #(["KUMONREN_SLACK_APP_TOKEN", "KUMONREN_SLACK_BOT_TOKEN"], []),
  #(["KUMONREN_TELEGRAM_TOKEN"], []),
  #(["KUMONREN_SPEECH_KEY"], [
    "KUMONREN_SPEECH_URL", "KUMONREN_SPEECH_MODEL", "KUMONREN_SPEECH_VOICE",
    "KUMONREN_SPEECH_PRICE",
  ]),
  #(["KUMONREN_TRANSCRIPTION_KEY"], [
    "KUMONREN_TRANSCRIPTION_URL", "KUMONREN_TRANSCRIPTION_MODEL",
    "KUMONREN_TRANSCRIPTION_PRICE",
  ]),
  #(["KUMONREN_LANGFUSE_PUBLIC_KEY", "KUMONREN_LANGFUSE_SECRET_KEY"], [
    "KUMONREN_LANGFUSE_URL",
  ]),
]

pub fn a_service_counts_as_not_stored_when_a_secret_of_it_does_not_open_test() -> Nil {
  use #(secrets, plain) <- list.each(services)
  use closed <- list.each(secrets)
  let rows = {
    use #(secrets, plain) <- list.flat_map(services)
    list.append(
      list.map(plain, Row(_, "v", False)),
      list.map(secrets, fn(name) {
        case name == closed {
          True -> Row(name, "other", True)
          False -> Row(name, "sealed", True)
        }
      }),
    )
  }
  let #(values, named) = handler.opened_values(seals(), rows)
  assert named == [closed]
  let gone = list.append(secrets, plain)
  let others =
    list.map(rows, fn(row) { row.name })
    |> list.filter(fn(name) { !list.contains(gone, name) })
  assert list.sort(dict.keys(values), string.compare)
    == list.sort(others, string.compare)
}

pub fn langfuse_project_keys_are_opened_for_effective_hub_settings_test() -> Nil {
  let url = "KUMONREN_LANGFUSE_URL"
  let public = "KUMONREN_LANGFUSE_PUBLIC_KEY"
  let secret = "KUMONREN_LANGFUSE_SECRET_KEY"
  let rows = [
    Row(url, "https://langfuse.internal", False),
    Row(public, public, True),
    Row(secret, secret, True),
  ]
  let seals =
    Seals(..seals(), open: fn(name, value) {
      case name == value {
        True -> Ok("opened-" <> name)
        False -> Error(ports.Unsealable)
      }
    })
  let assert #(values, []) = handler.opened_values(seals, rows)
  assert values
    == dict.from_list([
      #(url, "https://langfuse.internal"),
      #(public, "opened-" <> public),
      #(secret, "opened-" <> secret),
    ])
}

pub fn a_stored_name_outside_the_list_is_ignored_test() -> Nil {
  let rows = [Row("DATABASE_URL", "x", False)]
  assert handler.opened_values(seals(), rows) == #(dict.new(), [])
}

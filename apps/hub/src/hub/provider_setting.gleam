//// The settings of the endpoint that serves the model.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/list
import gleam/option.{type Option}
import gleam/result
import gleam/string
import hub/company.{type Problem, Invalid, Missing}
import model_providers
import models

const plan_name = "KUMONREN_PLAN_MODELS"

/// Through these, other people would give the agent work: company sign-in and
/// the chat bots.
const others_names = [
  "KUMONREN_OIDC_ISSUER", "KUMONREN_MATTERMOST_URL", "KUMONREN_SLACK_APP_TOKEN",
  "KUMONREN_TELEGRAM_TOKEN", "KUMONREN_DISCORD_TOKEN", "KUMONREN_TEAMS_APP_ID",
  "KUMONREN_WHATSAPP_TOKEN",
]

/// Whether a setting is of the installation: an added model reads it under
/// this name, not under its own prefix.
pub fn of_installation(name: String) -> Bool {
  name == plan_name || list.contains(others_names, name)
}

const format_name = "KUMONREN_MODEL_FORMAT"

/// How the provider is asked. Without a word its address tells.
pub fn format(
  get: fn(String) -> Option(String),
) -> Result(model_providers.Format, Problem) {
  model_providers.named_format(
    get(format_name) |> option.unwrap(""),
    get("KUMONREN_MODEL_URL") |> option.unwrap(""),
  )
  |> option.to_result(Invalid(format_name))
}

/// Also gives the endpoint and a digest of the credential: routes with the same
/// one share its quota. The key of the provider is its own secret: the engine must not hold it.
pub fn read(
  get: fn(String) -> Option(String),
  other_secrets: List(String),
  timeout_seconds: Int,
) -> Result(#(models.Provider, String, String), Problem) {
  let required = fn(name: String) -> Result(String, Problem) {
    get(name) |> option.to_result(Missing(name))
  }
  use url <- result.try(required("KUMONREN_MODEL_URL"))
  use key <- result.try(required("KUMONREN_MODEL_KEY"))
  use <- bool.guard(
    when: list.contains(other_secrets, key),
    return: Error(Invalid("KUMONREN_MODEL_KEY")),
  )
  // Without a value, the model thinks as hard as it does by itself.
  let effort = get("KUMONREN_REASONING_EFFORT") |> option.unwrap("")
  // Models paid by the ChatGPT plan of the one person here.
  let plan = get(plan_name) |> option.map(names) |> option.unwrap([])
  let others =
    list.any(others_names, fn(name) { option.unwrap(get(name), "") != "" })
  use <- bool.guard(
    when: plan != [] && others,
    return: Error(Invalid(plan_name)),
  )
  use format <- result.try(format(get))
  // A plan is served in chat completions alone. Its list is of the installation,
  // so it also names models of other providers.
  let native = model_providers.has_own_format(format)
  let model = get("KUMONREN_MODEL") |> option.unwrap("")
  use <- bool.guard(
    when: native && list.contains(plan, model),
    return: Error(Invalid(plan_name)),
  )
  let plan = case native {
    True -> []
    False -> plan
  }
  use provider <- result.map(
    model_providers.at(
      url:,
      format:,
      key:,
      timeout_ms: timeout_seconds * 1000,
      effort:,
      plan:,
    )
    |> result.map_error(fn(invalid) {
      case invalid.field {
        "url" -> Invalid("KUMONREN_MODEL_URL")
        "key" -> Invalid("KUMONREN_MODEL_KEY")
        "effort" -> Invalid("KUMONREN_REASONING_EFFORT")
        _ -> Invalid("KUMONREN_MODEL_TIMEOUT_SECONDS")
      }
    }),
  )
  #(provider, url, digest(url <> "\n" <> key))
}

fn names(text: String) -> List(String) {
  string.split(text, ",")
  |> list.map(string.trim)
  |> list.filter(fn(name) { name != "" })
}

fn digest(secret: String) -> String {
  crypto.hash(crypto.Sha256, bit_array.from_string(secret))
  |> bit_array.base16_encode
}

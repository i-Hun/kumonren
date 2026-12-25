//// The settings of the endpoint that serves the model.

import gleam/bool
import gleam/list
import gleam/option.{type Option}
import gleam/result
import hub/company.{type Problem, Invalid, Missing}
import models

/// The key of the provider is its own secret: the engine must not hold it.
pub fn read(
  get: fn(String) -> Option(String),
  other_secrets: List(String),
  timeout_seconds: Int,
) -> Result(#(models.Provider, String), Problem) {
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
  use provider <- result.map(
    models.openai_provider(
      url:,
      key:,
      timeout_ms: timeout_seconds * 1000,
      effort:,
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
  #(provider, url)
}

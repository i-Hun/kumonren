//// The settings of the endpoint that serves the model.

import gleam/bool
import gleam/list
import gleam/result
import hub/company.{type Problem, Invalid, Missing}
import models

/// The key of the provider is its own secret: the engine must not hold it.
pub fn read(
  get: fn(String) -> Result(String, Nil),
  other_secrets: List(String),
  timeout_seconds: Int,
) -> Result(#(models.Provider, String), Problem) {
  let required = fn(name) { get(name) |> result.replace_error(Missing(name)) }
  use url <- result.try(required("KUMOREN_MODEL_URL"))
  use key <- result.try(required("KUMOREN_MODEL_KEY"))
  use <- bool.guard(
    when: list.contains(other_secrets, key),
    return: Error(Invalid("KUMOREN_MODEL_KEY")),
  )
  use provider <- result.map(
    models.openai_provider(url:, key:, timeout_ms: timeout_seconds * 1000)
    |> result.map_error(fn(invalid) {
      case invalid.field {
        "url" -> Invalid("KUMOREN_MODEL_URL")
        "key" -> Invalid("KUMOREN_MODEL_KEY")
        _ -> Invalid("KUMOREN_MODEL_TIMEOUT_SECONDS")
      }
    }),
  )
  #(provider, url)
}

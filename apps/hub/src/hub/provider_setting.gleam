//// The settings of the endpoint that serves the model.

import gleam/bool
import gleam/list
import gleam/result
import hub/company
import models

/// The key of the provider is its own secret: the engine must not hold it.
pub fn read(
  get: fn(String) -> Result(String, Nil),
  other_secrets: List(String),
  timeout_seconds: Int,
) -> Result(models.Provider, company.Problem) {
  use url <- result.try(required(get, "KUMOREN_MODEL_URL"))
  use key <- result.try(required(get, "KUMOREN_MODEL_KEY"))
  use <- bool.guard(
    when: list.contains(other_secrets, key),
    return: Error(company.Invalid("KUMOREN_MODEL_KEY")),
  )
  models.openai_provider(url:, key:, timeout_ms: timeout_seconds * 1000)
  |> result.map_error(fn(invalid) {
    case invalid.field {
      "url" -> company.Invalid("KUMOREN_MODEL_URL")
      "key" -> company.Invalid("KUMOREN_MODEL_KEY")
      _ -> company.Invalid("KUMOREN_MODEL_TIMEOUT_SECONDS")
    }
  })
}

fn required(
  get: fn(String) -> Result(String, Nil),
  name: String,
) -> Result(String, company.Problem) {
  get(name) |> result.replace_error(company.Missing(name))
}

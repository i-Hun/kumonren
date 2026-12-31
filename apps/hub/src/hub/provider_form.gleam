//// What an administrator sends about a provider of models.

import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/web_providers
import model_providers.{type Settings}

/// What the provider is to be.
pub type Wanted {
  Wanted(
    settings: Settings,
    /// None keeps the stored key.
    key: Option(String),
    models: List(model_providers.Model),
    /// The revision that was read, or none for a new provider.
    revision: Option(Int),
  )
}

pub fn decoder() -> Decoder(Wanted) {
  let text = fn(name, next) {
    decode.optional_field(name, "", decode.string, next)
  }
  use kind <- decode.field("kind", {
    use name <- decode.then(decode.string)
    case list.key_find(model_providers.kinds, name) {
      Ok(kind) -> decode.success(kind)
      Error(Nil) -> decode.failure(model_providers.openai, "ProviderKind")
    }
  })
  use address <- text("address")
  use region <- text("region")
  use project <- text("project")
  use role <- decode.field("role", decode.optional(decode.string))
  use key <- decode.optional_field("key", None, decode.optional(decode.string))
  use models <- decode.field("models", decode.list(model_decoder()))
  use revision <- decode.field("revision", decode.optional(decode.int))
  let sign_in = case role {
    None -> model_providers.key
    Some(role) -> model_providers.cloud_role(string.trim(role))
  }
  let settings =
    model_providers.settings(
      kind,
      string.trim(address),
      string.trim(region),
      string.trim(project),
      sign_in,
    )
  decode.success(Wanted(settings:, key:, models:, revision:))
}

fn model_decoder() -> Decoder(model_providers.Model) {
  use name <- decode.field("name", decode.string)
  let given = fn(settings, value, start) {
    list.fold(settings, start, fn(found, setting: #(String, String, String)) {
      use so_far <- decode.then(found)
      use value <- decode.optional_field(setting.0, None, value)
      decode.success(case value {
        Some(value) -> [#(setting.0, value), ..so_far]
        None -> so_far
      })
    })
  }
  let number = decode.optional(decode.map(decode.int, int.to_string))
  use settings <- decode.then(
    given(web_providers.numbers, number, decode.success([]))
    |> given(web_providers.words, decode.optional(decode.string), _),
  )
  decode.success(model_providers.model(string.trim(name), settings))
}

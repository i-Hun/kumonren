//// The four settings of a paid media server: its URL, key, model and price.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/company.{type Problem, Invalid, Missing}
import models

pub type Server {
  Server(
    url: String,
    key: String,
    model: String,
    /// The version of the operator's prices, which the models require.
    price_version: String,
    /// Microdollars per answer.
    price: Int,
  )
}

/// Reads `prefix` with `_URL`, `_KEY`, `_MODEL` and `_PRICE`. Nothing set means
/// that the installation does without. With a part of the settings the hub does
/// not start. An empty value counts as not set, because Compose passes those.
pub fn read(
  get: fn(String) -> Option(String),
  other_secrets: List(String),
  prefix: String,
  build: fn(Server) -> Result(a, models.Invalid),
) -> Result(Option(a), Problem) {
  let value = fn(name) { get(name) |> option.unwrap("") }
  let url = prefix <> "_URL"
  let key = prefix <> "_KEY"
  let model = prefix <> "_MODEL"
  let price = prefix <> "_PRICE"
  let names = [url, key, model, price]
  use <- bool.guard(
    list.all(names, fn(name) { value(name) == "" }),
    return: Ok(None),
  )
  use Nil <- result.try(
    list.try_each(names, fn(name) {
      case value(name) {
        "" -> Error(Missing(name))
        _ -> Ok(Nil)
      }
    }),
  )
  use <- bool.guard(
    list.contains(other_secrets, value(key)),
    return: Error(Invalid(key)),
  )
  use amount <- result.try(
    int.parse(value(price)) |> result.replace_error(Invalid(price)),
  )
  build(Server(
    url: value(url),
    key: value(key),
    model: value(model),
    price_version: value("KUMONREN_PRICE_VERSION"),
    price: amount,
  ))
  |> result.map(Some)
  |> result.map_error(fn(invalid) {
    case invalid.field {
      "url" -> Invalid(url)
      "key" -> Invalid(key)
      "input_price" | "output_price" -> Invalid(price)
      "price_version" -> Invalid("KUMONREN_PRICE_VERSION")
      // `name`, the only field left.
      _ -> Invalid(model)
    }
  })
}

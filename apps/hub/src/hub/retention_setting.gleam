//// How long an installation keeps what people said (ADR-0103). Without a
//// setting nothing is deleted by age.

import gleam/int
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/company

/// Days, at least one.
pub type Retention {
  Retention(conversation_days: Option(Int), memory_days: Option(Int))
}

/// Everything is kept.
pub const keep_all = Retention(conversation_days: None, memory_days: None)

/// An error names the variable.
pub fn read(
  get: fn(String) -> Option(String),
) -> Result(Retention, company.Problem) {
  use conversation_days <- result.try(days(
    get,
    "KUMONREN_KEEP_CONVERSATIONS_DAYS",
  ))
  use memory_days <- result.map(days(get, "KUMONREN_KEEP_MEMORY_DAYS"))
  Retention(conversation_days:, memory_days:)
}

/// An empty value is no value: the files of Compose and Helm set one so.
fn days(
  get: fn(String) -> Option(String),
  name: String,
) -> Result(Option(Int), company.Problem) {
  case get(name) {
    None | Some("") -> Ok(None)
    Some(text) ->
      case int.parse(text) {
        Ok(number) if number >= 1 && number <= 36_500 -> Ok(Some(number))
        _ -> Error(company.Invalid(name))
      }
  }
}

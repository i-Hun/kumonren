//// Commands of the operator that also read a setting of the hub or stand on
//// their own.

import gleam/option.{type Option}
import gleam/result
import hub/host_preview
import hub/keyed_operator
import pog

pub type Failure {
  Keyed(keyed_operator.Failure)
  Preview(host_preview.Failure)
}

/// The text to print. `word` is `keyed` or `preview-hosts`.
pub fn run(
  database: pog.Connection,
  get: fn(String) -> Option(String),
  word: String,
  arguments: List(String),
) -> Result(String, Failure) {
  case word {
    "keyed" ->
      keyed_operator.run(database, get, arguments) |> result.map_error(Keyed)
    _ -> host_preview.run(database, arguments) |> result.map_error(Preview)
  }
}

pub fn describe(failure: Failure) -> String {
  case failure {
    Keyed(failure) -> keyed_operator.describe(failure)
    Preview(failure) -> host_preview.describe(failure)
  }
}

//// The settings of the trace export. `hub/config` reads the environment and
//// calls this with its reader.

import gleam/option.{type Option, None, Some}
import gleam/result
import hub/company.{type Problem, Invalid}
import hub/gateway

pub type Settings {
  /// Where one trace goes for each turn that has ended.
  Settings(url: String, texts: Texts)
}

/// Whether questions, answers, arguments and results leave the hub.
pub type Texts {
  TextsLeftOut
  TextsSent
}

const url_name = "KUMONREN_TRACES_URL"

const texts_name = "KUMONREN_TRACES_TEXTS"

/// Without an address there is no export. An error names the wrong setting; a
/// wrong word for the texts is one also without an address.
pub fn read(
  get: fn(String) -> Option(String),
) -> Result(Option(Settings), Problem) {
  use texts <- result.try(case get(texts_name) {
    None | Some("") | Some("off") -> Ok(TextsLeftOut)
    Some("on") -> Ok(TextsSent)
    Some(_) -> Error(Invalid(texts_name))
  })
  gateway.url(get(url_name))
  |> result.replace_error(Invalid(url_name))
  |> result.map(option.map(_, Settings(_, texts)))
}

//// The settings of the trace export. `hub/config` reads the environment and
//// calls this with its reader.

import gleam/option.{type Option}
import gleam/result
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

const url_name = "KUMOREN_TRACES_URL"

const texts_name = "KUMOREN_TRACES_TEXTS"

/// Without an address there is no export. An error names the wrong setting; a
/// wrong word for the texts is one also without an address.
pub fn read(
  get: fn(String) -> Result(String, Nil),
) -> Result(Option(Settings), String) {
  use texts <- result.try(case get(texts_name) {
    Error(Nil) | Ok("") | Ok("off") -> Ok(TextsLeftOut)
    Ok("on") -> Ok(TextsSent)
    Ok(_) -> Error(texts_name)
  })
  gateway.url(get(url_name))
  |> result.replace_error(url_name)
  |> result.map(option.map(_, Settings(_, texts)))
}

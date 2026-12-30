//// The settings of the trace export. `hub/config` reads the environment and
//// calls this with its reader.

import gleam/option.{type Option, None, Some}
import gleam/result
import hub/company
import hub/gateway
import hub/langfuse_settings

pub type Settings {
  /// Where one trace goes for each turn that has ended.
  Settings(url: String, texts: Texts)
  /// Only trace metadata goes to Langfuse, regardless of the generic text setting.
  Langfuse(destination: langfuse_settings.Destination)
}

pub type Problem {
  BadSetting(company.Problem)
  DestinationConflict
}

/// Whether questions, answers, arguments and results leave the hub.
pub type Texts {
  TextsLeftOut
  TextsSent
}

pub const url_name = "KUMONREN_TRACES_URL"

pub const conflict_help =
  "Set only one trace destination: clear "
  <> url_name
  <> " to use Langfuse, or clear "
  <> langfuse_settings.url_name
  <> " and both Langfuse keys to keep the generic receiver"

const texts_name = "KUMONREN_TRACES_TEXTS"

/// All three Langfuse settings must be present, or all absent. An empty
/// environment value counts as absent, like it does for the generic receiver.
pub fn read(
  get: fn(String) -> Option(String),
) -> Result(Option(Settings), Problem) {
  let url = get(langfuse_settings.url_name) |> option.unwrap("")
  let public = get(langfuse_settings.public_key_name) |> option.unwrap("")
  let secret = get(langfuse_settings.secret_key_name) |> option.unwrap("")
  let receiver = get(url_name)
  case url, public, secret, receiver {
    "", "", "", _ -> generic(get, receiver) |> result.map_error(BadSetting)
    "", _, _, _ ->
      Error(BadSetting(company.Missing(langfuse_settings.url_name)))
    _, "", _, _ ->
      Error(BadSetting(company.Missing(langfuse_settings.public_key_name)))
    _, _, "", _ ->
      Error(BadSetting(company.Missing(langfuse_settings.secret_key_name)))
    _, _, _, Some(other) if other != "" -> Error(DestinationConflict)
    _, _, _, _ ->
      langfuse_settings.validate(url, public, secret)
      |> result.map(fn(destination) { Some(Langfuse(destination)) })
      |> result.map_error(BadSetting)
  }
}

/// A wrong word for texts is an error even when there is no generic receiver.
fn generic(
  get: fn(String) -> Option(String),
  receiver: Option(String),
) -> Result(Option(Settings), company.Problem) {
  use texts <- result.try(case get(texts_name) {
    None | Some("") | Some("off") -> Ok(TextsLeftOut)
    Some("on") -> Ok(TextsSent)
    Some(_) -> Error(company.Invalid(texts_name))
  })
  gateway.url(receiver)
  |> result.replace_error(company.Invalid(url_name))
  |> result.map(option.map(_, Settings(_, texts)))
}

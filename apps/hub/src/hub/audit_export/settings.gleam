//// The settings of the export of the action log. `hub/config` reads the
//// environment and calls this with its reader.

import gleam/option.{type Option}
import gleam/result
import hub/company.{type Problem, Invalid}
import hub/gateway

const url_name = "KUMONREN_AUDIT_URL"

/// Where the entries of the action log go. Without an address there is no
/// export. An error names the setting.
pub fn read(
  get: fn(String) -> Option(String),
) -> Result(Option(String), Problem) {
  gateway.url(get(url_name)) |> result.replace_error(Invalid(url_name))
}

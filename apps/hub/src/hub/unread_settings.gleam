//// The settings of the hub that nothing reads, mostly mistyped names.

import gleam/json.{type Json}
import hub/config
import setting_names

const prefixes = ["KUMONREN_"]

/// What the log says at the start.
pub fn warnings() -> List(String) {
  setting_names.warnings(config.variables(), prefixes)
}

/// The names for the page of the setup. What is stored there has known names, so
/// the environment is enough.
pub fn field() -> #(String, Json) {
  let names = setting_names.unread(config.variables(), prefixes)
  #("unknown_settings", json.array(names, json.string))
}

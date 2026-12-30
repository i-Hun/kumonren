//// Several settings for a script, one a line, from one reading of the store.

import ffi
import gleam/dict.{type Dict}
import gleam/io
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/config.{type ConfigError}
import hub/objects_setting
import secret_store

/// What the command `settings` writes.
pub fn print(names: List(String)) -> Result(Nil, ConfigError) {
  ffi.ready_stdio_for_protocol()
  read(config.variables(), names) |> result.map(list.each(_, io.println))
}

/// A value with a line break or a zero byte is refused: the script would take it
/// apart or change it. Other
/// settings of the store are not read.
pub fn read(
  environment: Dict(String, String),
  names: List(String),
) -> Result(List(String), ConfigError) {
  let wanted =
    dict.filter(environment, fn(name, value) {
      list.contains(names, name) || !string.starts_with(value, "vault:")
    })
  use get <- result.try(
    objects_setting.one_record(wanted)
    |> result.try(fn(_) {
      secret_store.settings(wanted, apart: objects_setting.connections())
    })
    |> result.map_error(config.NotRead),
  )
  list.try_map(names, fn(name) {
    case get(name) {
      None -> Error(config.Missing(name))
      Some(value) ->
        case list.any(["\n", "\r", "\u{0}"], string.contains(value, _)) {
          True -> Error(config.Invalid(name))
          False -> Ok(value)
        }
    }
  })
}

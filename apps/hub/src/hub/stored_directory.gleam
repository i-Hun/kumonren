//// The settings of the company directory as they hold now: those that an
//// administrator set in the web UI stand in place of those of the environment.
//// The keys of both open the address of the directory.

import directory_settings.{type Settings}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/company.{type Scim, Scim}
import hub/scim_setting
import pog
import storage

/// `issuer` is the provider of the environment: the directory names its people
/// and nobody of another one. `None` when the directory is off.
pub fn current(
  database: pog.Connection,
  configured: Option(Scim),
  issuer: Option(String),
) -> Result(Option(Scim), storage.Failure) {
  let issuer =
    option.map(configured, fn(scim) { scim.issuer }) |> option.or(issuer)
  case issuer {
    // The one local user has no directory.
    None -> Ok(None)
    Some(issuer) -> {
      use stored <- result.try(directory_settings.read(database))
      use keys <- result.try(directory_settings.keys(database))
      let keys = list.map(keys, fn(key) { key.digest })
      case stored, configured, keys {
        Some(stored), _, _ -> {
          let own = option.map(configured, fn(scim) { scim.keys })
          let keys = list.append(option.unwrap(own, []), keys)
          read(stored, issuer, keys)
          |> result.map(Some)
          |> result.map_error(fn(wrong) {
            storage.Defect("directory settings: " <> wrong.field)
          })
        }
        None, Some(scim), _ ->
          Ok(Some(Scim(..scim, keys: list.append(scim.keys, keys))))
        None, None, [] -> Ok(None)
        None, None, [_, ..] ->
          Ok(Some(Scim(keys:, issuer:, claim: "sub", groups: [], allowed: [])))
      }
    }
  }
}

pub type Wrong {
  Wrong(field: String)
}

/// Checked as the settings of the environment are.
pub fn read(
  settings: Settings,
  issuer: String,
  keys: List(String),
) -> Result(Scim, Wrong) {
  let claim = string.trim(settings.claim)
  let allowed =
    list.map(settings.allowed_groups, fn(name) {
      string.lowercase(string.trim(name))
    })
  use groups <- result.try(
    list.try_map(settings.role_groups, scim_setting.group)
    |> result.replace_error(Wrong("role_groups")),
  )
  case claim == "" || string.contains(claim, " "), list.contains(allowed, "") {
    True, _ -> Error(Wrong("claim"))
    False, True -> Error(Wrong("allowed_groups"))
    False, False -> Ok(Scim(keys:, issuer:, claim:, groups:, allowed:))
  }
}

/// As it is stored and shown.
pub fn settings(scim: Scim, revision: Int) -> Settings {
  directory_settings.settings(
    scim.claim,
    list.map(scim.groups, scim_setting.group_text),
    scim.allowed,
    revision,
  )
}

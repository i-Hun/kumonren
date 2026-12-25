//// The settings of the copy of a company directory (SCIM, ADR-0091).
//// `hub/config` reads the environment and calls this with its reader.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/company.{type Company, type Problem, Invalid, Missing}
import rights

const token_name = "KUMONREN_SCIM_TOKEN"

const claim_name = "KUMONREN_SCIM_CLAIM"

/// `name=team/x:member`, `name=company:lead`, with a `;` between two.
const groups_name = "KUMONREN_SCIM_GROUPS"

const token_minimum = 32

pub type Scim {
  Scim(
    /// The key of the directory, and of nothing else.
    token: String,
    /// The provider whose people the directory names.
    issuer: String,
    /// The claim of an ID token that holds what the directory sends as
    /// `externalId`.
    claim: String,
    /// The role that a group gives, by the name of the group in lower case.
    groups: List(#(String, rights.Grant)),
  )
}

/// Off without a token. `secrets` may not be the token too.
pub fn read(
  get: fn(String) -> Option(String),
  company: Option(Company),
  secrets: List(String),
) -> Result(Option(Scim), Problem) {
  let get = fn(name) {
    case get(name) {
      Some("") | None -> None
      Some(value) -> Some(value)
    }
  }
  case get(token_name) {
    None ->
      case option.is_some(get(claim_name)), option.is_some(get(groups_name)) {
        False, False -> Ok(None)
        _, _ -> Error(Missing(token_name))
      }
    Some(token) -> {
      use company <- result.try(option.to_result(
        company,
        Missing("KUMONREN_OIDC_ISSUER"),
      ))
      use <- bool.guard(
        string.length(token) < token_minimum || list.contains(secrets, token),
        Error(Invalid(token_name)),
      )
      let claim = get(claim_name) |> option.unwrap("sub")
      use <- bool.guard(string.contains(claim, " "), Error(Invalid(claim_name)))
      use groups <- result.map(
        groups(get(groups_name) |> option.unwrap(""))
        |> result.replace_error(Invalid(groups_name)),
      )
      Some(Scim(token:, issuer: company.settings.issuer, claim:, groups:))
    }
  }
}

/// A part of the setting that gives no role.
type Unreadable {
  Unreadable
}

fn groups(text: String) -> Result(List(#(String, rights.Grant)), Unreadable) {
  string.split(text, ";")
  |> list.map(string.trim)
  |> list.filter(fn(entry) { entry != "" })
  |> list.try_map(group)
}

/// The name of a group may hold `=`, so the last one divides.
fn group(entry: String) -> Result(#(String, rights.Grant), Unreadable) {
  case list.reverse(string.split(entry, "=")) {
    [given, first, ..rest] -> {
      let name =
        list.reverse([first, ..rest])
        |> string.join("=")
        |> string.trim
        |> string.lowercase
      use grant <- result.try(case string.split(string.trim(given), ":") {
        [scope, "member"] -> Ok(rights.Grant(scope, rights.Member))
        [scope, "lead"] -> Ok(rights.Grant(scope, rights.Lead))
        _ -> Error(Unreadable)
      })
      use <- bool.guard(
        name == "" || !rights.can_be_given(grant),
        Error(Unreadable),
      )
      Ok(#(name, grant))
    }
    _ -> Error(Unreadable)
  }
}

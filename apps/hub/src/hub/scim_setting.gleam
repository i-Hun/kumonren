//// The settings of the copy of a company directory (SCIM, ADR-0091).
//// `hub/config` reads the environment and calls this with its reader.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/company.{
  type Company, type Problem, type Scim, Invalid, Missing, Scim,
}
import rights

const token_name = "KUMONREN_SCIM_TOKEN"

const claim_name = "KUMONREN_SCIM_CLAIM"

/// `name=team/x:member`, `name=company:lead`, with a `;` between two.
const groups_name = "KUMONREN_SCIM_GROUPS"

const token_minimum = 32

/// The directory is off without a token. The answer is the company with its
/// settings, and `secrets` with the secrets of sign-in and of the directory:
/// no two settings may hold the same one.
pub fn read(
  get: fn(String) -> Option(String),
  company: Option(Company),
  secrets: List(String),
) -> Result(#(Option(Company), List(String)), Problem) {
  use secrets <- result.try(company.secrets(company, secrets))
  use scim <- result.map(directory(get, company, secrets))
  case company, scim {
    Some(company), Some(scim) -> #(
      Some(company.Company(..company, scim: Some(scim))),
      [scim.token, ..secrets],
    )
    _, _ -> #(company, secrets)
  }
}

fn directory(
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

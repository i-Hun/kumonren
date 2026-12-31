//// The settings of the copy of a company directory (SCIM).
//// `hub/config` reads the environment and calls this with its reader.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/company.{
  type Company, type Problem, type Scim, Invalid, Missing, Scim,
}
import hub/reply
import people
import rights
import wisp.{type Request}

const token_name = "KUMONREN_SCIM_TOKEN"

/// One more key, only while the directory changes from one to the other.
const other_name = "KUMONREN_SCIM_TOKEN_OTHER"

const claim_name = "KUMONREN_SCIM_CLAIM"

/// `name=team/x:member`, `name=company:lead`, `name=company:operator` or
/// `name=company:auditor`, with a `;` between two.
const groups_name = "KUMONREN_SCIM_GROUPS"

/// Names of groups with a `;` between two. Without it the directory admits
/// everybody whom it holds.
const allowed_name = "KUMONREN_SCIM_ALLOWED_GROUPS"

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
      Some(
        company.Company(..company, door: door(company, scim), scim: Some(scim)),
      ),
      [scim.token, ..list.append(option.values([scim.other]), secrets)],
    )
    _, _ -> #(company, secrets)
  }
}

/// With a list of groups, somebody who signs in waits until the directory names
/// them in one of those, whatever the admission says.
fn door(company: Company, scim: Scim) -> people.Door {
  case company.door {
    people.Everybody(first_administrator:) ->
      case scim.allowed {
        [] -> company.door
        [_, ..] -> people.ApprovedOnly(first_administrator:)
      }
    people.ApprovedOnly(..) -> company.door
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
    None -> {
      let others = [other_name, claim_name, groups_name, allowed_name]
      case option.values(list.map(others, get)) {
        [] -> Ok(None)
        [_, ..] -> Error(Missing(token_name))
      }
    }
    Some(token) -> {
      use company <- result.try(option.to_result(
        company,
        Missing("KUMONREN_OIDC_ISSUER"),
      ))
      let usable = fn(token, taken) {
        string.length(token) >= token_minimum && !list.contains(taken, token)
      }
      use <- bool.guard(!usable(token, secrets), Error(Invalid(token_name)))
      let other = get(other_name)
      use <- bool.guard(
        option.map(other, usable(_, [token, ..secrets])) == Some(False),
        Error(Invalid(other_name)),
      )
      let claim = get(claim_name) |> option.unwrap("sub")
      use <- bool.guard(string.contains(claim, " "), Error(Invalid(claim_name)))
      use allowed <- result.try(allowed(get(allowed_name)))
      use groups <- result.map(
        groups(get(groups_name) |> option.unwrap(""))
        |> result.replace_error(Invalid(groups_name)),
      )
      Some(Scim(
        token:,
        other:,
        issuer: company.settings.issuer,
        claim:,
        groups:,
        allowed:,
      ))
    }
  }
}

/// The key that a request has to show. While the directory changes from one key
/// to the other it is either of the two.
pub fn token_for(scim: Scim, request: Request) -> String {
  case scim.other {
    Some(other) ->
      case reply.has_token(request, other) {
        True -> other
        False -> scim.token
      }
    None -> scim.token
  }
}

/// A list that names no group would shut out everybody or let everybody in:
/// neither is meant.
fn allowed(setting: Option(String)) -> Result(List(String), Problem) {
  case setting {
    None -> Ok([])
    Some(text) ->
      case
        string.split(text, ";")
        |> list.map(fn(name) { string.lowercase(string.trim(name)) })
        |> list.filter(fn(name) { name != "" })
      {
        [] -> Error(Invalid(allowed_name))
        names -> Ok(names)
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
        [scope, "auditor"] -> Ok(rights.Grant(scope, rights.Auditor))
        [scope, "operator"] -> Ok(rights.Grant(scope, rights.Operator))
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

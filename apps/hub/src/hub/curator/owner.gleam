//// What the curator knows of one scope: its settings, its skills in use and
//// who pays for the work on them.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/skill_version.{type Stores, Stores}
import hub/skills
import hub/working_scope
import people
import registry
import skill_curation.{type Settings}
import skill_curator
import skill_hub
import storage

pub const instructions = "SKILL.md"

/// Why a pass did not finish. It is tried again.
pub type Failure {
  Stored(storage.Failure)
  Skills(String)
}

pub fn failure_to_string(failure: Failure) -> String {
  case failure {
    Stored(failure) -> string.inspect(failure)
    Skills(detail) -> detail
  }
}

pub fn stored(result: Result(a, storage.Failure)) -> Result(a, Failure) {
  result.map_error(result, Stored)
}

pub fn versioned(
  result: Result(a, skill_version.Failure),
) -> Result(a, Failure) {
  result.map_error(result, fn(failure) {
    Skills(skill_version.failure_to_string(failure))
  })
}

pub fn stores(context: Context) -> Stores {
  Stores(skills.store(context), registry.postgres(context.database))
}

/// The settings that hold for the skills of a scope.
pub fn settings(context: Context, scope: String) -> Result(Settings, Failure) {
  use installation <- result.try(
    skill_curator.settings(context.database, "installation") |> stored,
  )
  use own <- result.map(
    skill_curator.settings(context.database, skill_curation.owner_of(scope))
    |> stored,
  )
  skill_curation.effective(installation, own)
}

pub fn personal(scope: String) -> Bool {
  string.starts_with(scope, "personal/")
}

/// The skills of the scope that are in use and not archived or excluded.
/// Agents are no skills.
pub fn candidates(
  context: Context,
  scope: String,
) -> Result(List(skill_hub.Found), Failure) {
  use excluded <- result.try(
    skill_curator.excluded(context.database, [scope]) |> stored,
  )
  use found <- result.map(
    skill_hub.find_skills(
      skills.store(context),
      scopes: [scope],
      label: working_scope.in_use,
      words: "",
    )
    |> result.map_error(fn(refusal) { Skills(string.inspect(refusal)) }),
  )
  list.filter(found, fn(skill) {
    skill.scope == scope
    && !skill.agent
    && !list.contains(excluded, #(scope, skill.name))
  })
}

/// The owner of a personal skill, for a shared one the author of its newest
/// version. `None` when no work may start for them now.
pub fn payer(
  context: Context,
  scope: String,
  history: registry.History,
) -> Option(String) {
  let person = case string.split_once(scope, "personal/") {
    Ok(#("", person)) -> Some(person)
    _ ->
      list.fold(history.versions, None, fn(newest, version) {
        case newest {
          Some(#(number, _)) if number >= version.number -> newest
          _ -> Some(#(version.number, version.author))
        }
      })
      |> option.map(fn(found) { found.1 })
  }
  option.then(person, fn(person) {
    case context.may_start(person) == Ok(people.MayStart) {
      True -> Some(person)
      False -> None
    }
  })
}

/// A draft or a version in review.
pub fn open_change(history: registry.History) -> Bool {
  list.any(history.versions, fn(version) {
    version.state == registry.Draft || version.state == registry.InReview
  })
}

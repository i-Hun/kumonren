//// Prepare and stage plain skills in the person's own scope. Distribution
//// imports do not submit, publish, or move a skill's label.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import pog
import registry
import rights
import skill_hub
import storage

pub type Refusal {
  InvalidSkill
  Conflict
  Rights(rights.Refusal)
  Registry(registry.Refusal)
  Skill(skill_hub.Refusal)
  Database(storage.Failure)
}

type Plan {
  First
  ReplaceAfter(version: registry.Version)
}

pub fn prepare(
  name: String,
  entries: List(skill_hub.Entry),
) -> Result(skill_hub.Package, Refusal) {
  let directory = "skills/" <> name
  let path = directory <> "/SKILL.md"
  use <- bool.guard(
    when: case entries {
      [entry] -> entry.path != path
      _ -> True
    },
    return: Error(InvalidSkill),
  )
  use package <- result.try(
    skill_hub.read_package(entries, under: directory)
    |> result.replace_error(InvalidSkill),
  )
  use Nil <- result.try(validate(name, package))
  Ok(package)
}

/// Reads only: the caller may use a read-only preview snapshot.
pub fn check(
  database: pog.Connection,
  person: String,
  name: String,
  previous: Option(String),
) -> Result(Nil, Refusal) {
  let scope = "personal/" <> person
  use Nil <- result.try(
    rights.check(
      rights.postgres(database),
      person:,
      action: rights.Write,
      scope:,
    )
    |> result.map_error(Rights),
  )
  let record = registry.Record(scope, registry.Skill, name)
  let history =
    registry.read_history(registry.postgres(database), scopes: [scope], record:)
  plan(database, record, previous, history) |> result.replace(Nil)
}

/// This participates in the caller's transaction, so the draft, its origin,
/// and the installation receipt can be committed together.
pub fn stage(
  database: pog.Connection,
  person: String,
  name: String,
  previous: Option(String),
  package: skill_hub.Package,
  source: skill_hub.Source,
) -> Result(String, Refusal) {
  use Nil <- result.try(validate(name, package))
  use <- bool.guard(
    when: skill_hub.source_kind(source) != "git",
    return: Error(InvalidSkill),
  )
  let id =
    crypto.strong_random_bytes(16)
    |> bit_array.base16_encode
    |> string.lowercase
  use transaction <- storage.transaction(database, Database)
  let scope = "personal/" <> person
  use Nil <- result.try(
    rights.check_locked(transaction, person:, action: rights.Write, scope:)
    |> result.map_error(Rights),
  )
  let record = registry.Record(scope, registry.Skill, name)
  let history = registry.locked_history(transaction, scopes: [scope], record:)
  use planned <- result.try(plan(transaction, record, previous, history))
  use number <- result.try(next(transaction, record, person, planned))
  use imported <- result.try(
    skill_hub.import_package(
      skill_hub.postgres(transaction),
      id:,
      scope:,
      source:,
      package:,
      person:,
    )
    |> result.map_error(Skill),
  )
  // A concurrent first save need not have found a row to lock. The normal
  // import cannot take over a local draft; if it found a newer slot instead,
  // refuse the whole transaction rather than appending to a local skill.
  use Nil <- result.try(case imported.skills, imported.left_out {
    [draft], [] if draft.name == name && draft.version == number -> Ok(Nil)
    _, _ -> Error(Conflict)
  })
  use identity <- result.map(resource_id(transaction, record))
  int.to_string(identity) <> ":" <> int.to_string(number)
}

fn validate(name: String, package: skill_hub.Package) -> Result(Nil, Refusal) {
  case skill_hub.is_plain_skill(package, name) {
    True -> Ok(Nil)
    False -> Error(InvalidSkill)
  }
}

fn plan(
  database: pog.Connection,
  record: registry.Record,
  previous: Option(String),
  history: Result(registry.History, registry.Refusal),
) -> Result(Plan, Refusal) {
  case history, previous {
    Error(refusal), None if refusal == registry.NotFound -> Ok(First)
    Error(refusal), Some(_) if refusal == registry.NotFound -> Error(Conflict)
    Ok(_), None -> Error(Conflict)
    Error(refusal), _ -> Error(Registry(refusal))
    Ok(history), Some(previous) -> {
      use #(identity, version) <- result.try(locator(previous))
      use live <- result.try(resource_id(database, record))
      use latest <- result.try(
        list.last(history.versions) |> result.replace_error(Conflict),
      )
      use <- bool.guard(
        when: live != identity || latest.number != version,
        return: Error(Conflict),
      )
      use origin <- result.try(
        skill_hub.origin(
          skill_hub.postgres(database),
          scope: record.scope,
          name: record.name,
          version:,
        )
        |> result.map_error(Skill),
      )
      case origin {
        Some(#(source, digest)) if digest == latest.sha256 ->
          case skill_hub.source_kind(source) {
            "git" -> Ok(ReplaceAfter(latest))
            _ -> Error(Conflict)
          }
        _ -> Error(Conflict)
      }
    }
  }
}

fn next(
  transaction: pog.Connection,
  record: registry.Record,
  person: String,
  plan: Plan,
) -> Result(Int, Refusal) {
  case plan {
    First -> Ok(1)
    ReplaceAfter(prior) -> {
      use Nil <- result.try(case prior.state {
        registry.Draft ->
          registry.supersede_skill_draft(
            transaction,
            scopes: [record.scope],
            scope: record.scope,
            name: record.name,
            version: prior.number,
            sha256: prior.sha256,
            person:,
          )
          |> result.map_error(Registry)
        registry.InReview | registry.Published | registry.Rejected -> Ok(Nil)
      })
      Ok(prior.number + 1)
    }
  }
}

fn resource_id(
  database: pog.Connection,
  record: registry.Record,
) -> Result(Int, Refusal) {
  registry.resource_id(database, scopes: [record.scope], record:)
  |> result.map_error(Registry)
}

fn locator(locator: String) -> Result(#(Int, Int), Refusal) {
  use #(identity, version) <- result.try(
    string.split_once(locator, ":") |> result.replace_error(Conflict),
  )
  use identity <- result.try(
    int.parse(identity) |> result.replace_error(Conflict),
  )
  use version <- result.map(
    int.parse(version) |> result.replace_error(Conflict),
  )
  #(identity, version)
}

pub fn message(refusal: Refusal) -> String {
  case refusal {
    InvalidSkill ->
      "expected a single SKILL.md with matching name and basic front matter"
    Conflict -> "the skill has a local or changed version"
    Rights(_) -> "the personal scope does not allow skill changes"
    Registry(_) | Skill(_) | Database(_) -> "could not stage the skill draft"
  }
}

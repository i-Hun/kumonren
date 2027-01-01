//// Resolve a live registry label, excluding archived skills.

import gleam/bool
import gleam/list
import gleam/result
import registry
import skill_hub/archive
import skill_hub/domain
import skill_hub/postgres as shared
import skill_hub/store
import skill_hub/versions

pub const find_cards = shared.find_cards

pub const list_shared = shared.list_shared

pub fn read_label(
  database: store.Database,
  key: domain.Key,
  label: String,
) -> Result(domain.Stored, registry.Refusal) {
  use archived <- result.try(archived(database, [key.scope]))
  case list.contains(archived, #(key.scope, key.name)) {
    True -> Error(registry.NotFound)
    False -> versions.read_label(database, key, label)
  }
}

/// `read_label` for many skills, given as scope and name, with one query for
/// the archives and one for the texts. A skill that it would not find is not in
/// the list.
pub fn read_labels(
  database: store.Database,
  skills: List(#(String, String)),
  label: String,
) -> Result(List(#(#(String, String), domain.Stored)), registry.Refusal) {
  use <- bool.guard(skills == [], Ok([]))
  let scopes = list.unique(list.map(skills, fn(skill) { skill.0 }))
  use archived <- result.try(archived(database, scopes))
  list.filter(skills, fn(skill) { !list.contains(archived, skill) })
  |> versions.read_labels(database, scopes, _, label)
}

/// Scope and name of the archived skills of these scopes.
fn archived(
  database: store.Database,
  scopes: List(String),
) -> Result(List(#(String, String)), registry.Refusal) {
  archive.list(database.connection, scopes)
  |> result.map(list.map(_, fn(one) { #(one.scope, one.name) }))
  |> result.map_error(shared.refusal)
}

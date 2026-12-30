//// Resolve a live registry label, excluding archived skills.

import gleam/list
import gleam/result
import registry
import skill_hub/archive
import skill_hub/domain
import skill_hub/postgres as shared
import skill_hub/store
import skill_hub/versions
import storage

pub const find_cards = shared.find_cards

pub const list_shared = shared.list_shared

pub fn read_label(
  database: store.Database,
  key: domain.Key,
  label: String,
) -> Result(domain.Stored, registry.Refusal) {
  use archived <- result.try(
    archive.list(database.connection, [key.scope])
    |> result.map_error(fn(failure) {
      case failure {
        storage.Unavailable -> registry.TryAgain
        storage.Constraint(detail) | storage.Defect(detail) ->
          registry.Failed(detail)
      }
    }),
  )
  case
    list.any(archived, fn(one) {
      one.scope == key.scope && one.name == key.name
    })
  {
    True -> Error(registry.NotFound)
    False -> versions.read_label(database, key, label)
  }
}

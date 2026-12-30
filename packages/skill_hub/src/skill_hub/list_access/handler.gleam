//// Slice: every change of the access to a skill, for its owner.

import gleam/result
import skill_hub/domain
import skill_hub/list_access/postgres
import skill_hub/store

/// Refused for anybody who does not act for the owner.
pub fn handle(
  database: store.Database,
  skill: domain.Key,
) -> Result(List(domain.AccessChange), store.Refusal) {
  use _ <- result.try(
    postgres.owned(database, skill) |> result.map_error(domain.Refused),
  )
  postgres.list(database.connection, skill) |> result.map_error(domain.Refused)
}

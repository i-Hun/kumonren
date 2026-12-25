//// Slice: every change of the access to a skill, for its owner.

import gleam/result
import skill_hub/domain
import skill_hub/ports

/// Refused for anybody who does not act for the owner.
pub fn handle(
  store: ports.Store(refusal),
  skill: domain.Key,
) -> Result(List(domain.AccessChange), domain.Refusal(refusal)) {
  use _ <- result.try(store.owned(skill) |> result.map_error(domain.Refused))
  store.list_access(skill) |> result.map_error(domain.Refused)
}

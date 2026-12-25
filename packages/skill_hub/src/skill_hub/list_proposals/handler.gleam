//// Slice: the proposals that concern a person, without their files.

import gleam/result
import skill_hub/domain
import skill_hub/ports

/// What the skills of `scopes` got, and what `scopes` sent while the skill may
/// still be used in one of `using`.
pub fn handle(
  store: ports.Store(refusal),
  scopes: List(String),
  using: List(String),
) -> Result(List(domain.Proposal), domain.Refusal(refusal)) {
  store.list_proposals(scopes, using) |> result.map_error(domain.Refused)
}

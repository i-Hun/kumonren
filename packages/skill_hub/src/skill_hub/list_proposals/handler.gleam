//// Slice: the proposals that concern a person, without their files.

import gleam/result
import skill_hub/domain
import skill_hub/ports

pub fn handle(
  store: ports.Store(refusal),
  scopes: List(String),
  using: List(String),
) -> Result(List(domain.Proposal), domain.Refusal(refusal)) {
  store.list_proposals(scopes, using) |> result.map_error(domain.Refused)
}

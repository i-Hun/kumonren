//// Slice: the records of a team, for its members.

import memory/domain
import memory/ports

pub fn handle(
  store: ports.Store,
  person person: String,
  team team: String,
) -> Result(List(domain.Record), ports.StoreError) {
  store.list_team(person, team)
}

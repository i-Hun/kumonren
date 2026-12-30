//// An invalid proposal identifier is different from a missing proposal.

import registry
import skill_hub
import skill_hub/database

pub fn only_well_formed_proposal_ids_are_looked_up_test() -> Nil {
  use database <- database.with_db
  let store = skill_hub.postgres(database)
  let scope = database.fresh()
  let read = fn(id) {
    skill_hub.read_proposal(store, scopes: [scope], using: [scope], id:)
  }
  assert read("a b") == Error(skill_hub.Refused(registry.Invalid("id")))
  assert read(scope) == Error(skill_hub.Refused(registry.NotFound))
}

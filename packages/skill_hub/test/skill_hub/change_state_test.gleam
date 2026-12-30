//// Registry steps and cards use the open transaction of the curator.

import gleam/list
import gleam/string
import registry
import skill_curator
import skill_hub
import skill_hub/database
import storage

pub fn a_curator_rollback_discards_both_the_draft_and_its_card_test() -> Nil {
  use database <- database.with_db
  let scope = database.fresh()
  let store = skill_hub.postgres(database)
  let digest =
    storage.transaction(
      database,
      fn(failure) { panic as string.inspect(failure) },
      fn(tx) {
        let store = skill_curator.in_transaction(tx)
        let assert Ok(registry.Done) =
          database.save(store, scope, 1, database.skill(scope))
        let sha256 = database.inspect(store, scope, 1).sha256
        assert database.step(store, scope, 1, registry.Submit)
          == Ok(registry.Done)
        assert database.cards(tx, sha256) == 0
        assert database.step(store, scope, 1, registry.Publish)
          == Ok(registry.Done)
        assert database.cards(tx, sha256) == 1
        Error(sha256)
      },
    )
  let assert Error(sha256) = digest
  assert database.cards(database, sha256) == 0
  use step <- list.each([registry.Submit, registry.Publish, registry.Reject])
  assert skill_hub.change_state(
      store,
      scopes: [scope],
      scope:,
      name: "month-report",
      version: 1,
      sha256:,
      step:,
      person: "bob",
    )
    == Error(skill_hub.Refused(registry.NotFound))
}

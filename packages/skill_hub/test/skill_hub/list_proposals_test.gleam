//// Proposals stay in chronological order after a decision.

import gleam/list
import registry
import skill_hub
import skill_hub/database

pub fn a_decided_proposal_stays_before_a_newer_one_test() -> Nil {
  use database <- database.with_db
  let store = skill_hub.postgres(database)
  let owner = database.fresh()
  let other = database.fresh()
  database.in_use(database, owner)
  let first = other <> "/first"
  let second = other <> "/second"
  let propose = fn(id) {
    assert skill_hub.propose(
        store,
        scopes: [other],
        using: [owner],
        from: other,
        scope: owner,
        name: "month-report",
        id:,
        base: 1,
        files: [skill_hub.File("docs/note.md", id), ..database.skill(owner)],
        note: "Changes the note.",
        person: "ann",
      )
      == Ok(registry.Done)
  }
  propose(first)
  propose(second)
  let assert Ok(registry.Done) =
    skill_hub.decide_proposal(
      store,
      scopes: [owner],
      id: first,
      decision: skill_hub.Decline("No."),
      person: "bob",
    )
  let assert Ok(found) =
    skill_hub.list_proposals(store, scopes: [other], using: [owner])
  assert list.map(found, fn(proposal) { proposal.id }) == [first, second]
  assert skill_hub.list_proposals(store, scopes: [other], using: []) == Ok([])
}

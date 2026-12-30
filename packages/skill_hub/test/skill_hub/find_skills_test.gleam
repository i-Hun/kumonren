//// Search words match the name or the description, including shared cards.

import gleam/list
import registry
import skill_hub
import skill_hub/database
import skill_hub/fake

pub fn all_words_must_match_the_own_or_shared_card_test() -> Nil {
  use database <- database.with_db
  let store = skill_hub.postgres(database)
  let owner = database.fresh()
  let other = database.fresh()
  database.in_use(database, owner)
  let agent = [
    skill_hub.File(
      "AGENT.md",
      "---\nname: month-report\ndescription: Writes an offer.\n---\nWrite it.\n",
    ),
  ]
  let assert Ok(registry.Done) =
    database.save(store, other, 1, database.skill(other))
  let assert Ok(registry.Done) = database.step(store, other, 1, registry.Submit)
  let assert Ok(registry.Done) = database.step(store, other, 1, registry.Reject)
  let assert Ok(registry.Done) = database.save(store, other, 2, agent)
  let assert Ok(registry.Done) = database.step(store, other, 2, registry.Submit)
  let assert Ok(registry.Done) =
    database.step(store, other, 2, registry.Publish)
  let assert Ok(registry.Done) =
    registry.move_label(
      registry.postgres(database),
      scopes: [other],
      record: database.record(other),
      label: "production",
      version: 2,
      seen: 0,
      person: "ann",
    )
  let assert Ok(registry.Done) =
    skill_hub.change_access(
      store,
      scopes: [other],
      scope: other,
      name: "month-report",
      with: owner,
      grant: skill_hub.given,
      seen: 0,
      person: "ann",
    )
  let own =
    skill_hub.Found(
      scope: owner,
      name: "month-report",
      description: fake.card.description,
      version: 1,
      sha256: database.inspect(store, owner, 1).sha256,
      agent: False,
    )
  let shared =
    skill_hub.Found(
      scope: other,
      name: "month-report",
      description: "Writes an offer.",
      version: 2,
      sha256: database.inspect(store, other, 2).sha256,
      agent: True,
    )
  let find = fn(words) {
    let assert Ok(found) =
      skill_hub.find_skills(store, scopes: [owner], label: "production", words:)
    found
  }
  let all = find("")
  assert list.length(all) == 2
  assert list.contains(all, own)
  assert list.contains(all, shared)
  assert find("REPORT month") == all
  assert find("  offer ") == [shared]
  assert find("tables month") == [own]
  assert find("offer tables") == []
}

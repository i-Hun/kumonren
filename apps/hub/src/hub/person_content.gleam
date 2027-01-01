//// Personal content outside conversations and memory, in the same transaction.

import agent_distribution
import agent_keys
import autonomy_store
import browser
import gleam/list
import gleam/result
import instructions
import mattermost_erasure
import mcp_hub
import pog
import registry
import skill_erasure
import storage
import task_erasure
import trigger_erasure
import webhook_erasure
import wiki_erasure

/// Stop automation before conversation erasure can report Busy. The final
/// cleanup repeats this under the same fence in case new work was added.
pub fn stop_automation(
  database: pog.Connection,
  person_id: String,
) -> Result(Nil, storage.Failure) {
  use transaction <- storage.transaction(database, fn(failure) { failure })
  use Nil <- result.try(agent_distribution.hold(transaction, person_id))
  trigger_erasure.of_person(transaction, person_id)
}

pub fn erase(
  transaction: pog.Connection,
  person_id: String,
) -> Result(Nil, storage.Failure) {
  use Nil <- result.try(agent_distribution.hold(transaction, person_id))
  use Nil <- result.try(agent_distribution.erase(transaction, person_id))
  use Nil <- result.try(trigger_erasure.of_person(transaction, person_id))
  use Nil <- result.try(task_erasure.board(transaction, "person/" <> person_id))
  use Nil <- result.try(instructions.erase(transaction, person: person_id))
  use Nil <- result.try(autonomy_store.erase_person(transaction, person_id))
  use Nil <- result.try(webhook_erasure.of_person(transaction, person_id))
  use Nil <- result.try(wiki_erasure.person(transaction, person_id))
  use Nil <- result.try(mcp_hub.distribution.erase_person(
    transaction,
    person_id,
  ))
  let scope = "personal/" <> person_id
  use Nil <- result.try(agent_keys.erase_person(transaction, person_id))
  use versions <- result.try(registry.erase_scope(transaction, scope:))
  use proposed <- result.try(skill_erasure.scope(transaction, scope:))
  let digests = list.append(versions, proposed)
  use unused <- result.try(registry.unused_digests(transaction, digests))
  use Nil <- result.try(skill_erasure.cards(transaction, unused))
  use Nil <- result.try(mcp_hub.forget_person_keys(transaction, person_id))
  use Nil <- result.try(browser.forget(transaction, person_id))
  mattermost_erasure.of_person(transaction, person_id)
}

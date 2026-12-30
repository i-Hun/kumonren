//// A surviving conversation choice does not rewrite an earlier claim.

import gleam/option.{None}
import gleam/string
import hub/agent_support
import hub/named_memory_support as named
import hub/question_support
import hub/support.{Turn}
import skill_hub

pub fn a_legacy_late_choice_does_not_change_a_replayed_default_turn_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  let name = named.publish(context)
  let session = support.fresh("legacy-chat")
  let #(key, initial) = support.open_and_claim(context, session)
  let id = support.text_of(initial, "turn_id")
  assert string.contains(initial, "\"agent\":null")
  let turn = Turn(id, support.text_of(initial, "token"), key)
  question_support.person_is_asked(context, turn)
  let fact = support.fresh("default-memory")
  let _ = named.remember(context, turn, fact)

  // The old intake could append this choice while an earlier turn ran.
  let assert Ok(True) =
    skill_hub.choose_agent(
      database,
      conversation: session,
      scope: named.scope,
      name:,
    )
  let assert #(200, replay) = support.claim(context, key)
  assert support.text_of(replay, "turn_id") == id
  assert string.contains(replay, "\"agent\":null")
  let replayed = Turn(id, support.text_of(replay, "token"), key)
  assert string.contains(
    named.call(context, replayed, "recall", "query", fact),
    fact,
  )
  named.finish(context, replayed)

  let #(fresh, claim) =
    agent_support.asked(
      context,
      support.fresh("named-chat"),
      "person/local/" <> name,
    )
  assert string.contains(claim, "Careful notes.")
  assert !string.contains(
    named.call(context, fresh, "recall", "query", fact),
    fact,
  )
  named.finish(context, fresh)
}

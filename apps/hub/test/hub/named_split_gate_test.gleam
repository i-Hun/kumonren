//// Delegation cannot transmit private material between personal agents.

import gleam/option.{None}
import gleam/string
import hub/agent_support
import hub/delegation_support as split
import hub/send_support
import hub/split_parts
import hub/support

pub fn a_split_can_name_its_own_agent_but_not_another_personal_agent_test() -> Nil {
  use database <- support.with_database
  let context = support.with_sandboxes(support.hub(database, None))
  support.drain(context)
  let own = support.fresh("personal-agent")
  let other = support.fresh("personal-agent")
  let scope = "personal/local"
  agent_support.publish(
    database,
    scope,
    own,
    1,
    "tools: [sandbox, split_task, recall]\n",
    "Lead.",
  )
  agent_support.publish(
    database,
    scope,
    other,
    1,
    "tools: [sandbox, recall]\n",
    "Another personal agent.",
  )
  let #(lead, claim) =
    agent_support.asked(context, support.fresh("lead"), "person/local/" <> own)
  let part = split.part(support.fresh("Part"), "person/local/" <> other)
  let blocked = split.split(context, lead, [part])
  assert blocked != send_support.waiting
  assert string.contains(
    send_support.content(blocked),
    "a different personal agent",
  )
  assert !string.contains(claim, scope <> "/" <> other)
  let part = split.part(support.fresh("Part"), "person/local/" <> own)
  split.splits(context, lead, [part])
  let #(worker, _) = split.take(context, part.title)
  split.finish(context, worker, "Done")
  split_parts.pass(context)
  let #(resumed, _) = split.take(context, support.text_of(claim, "question"))
  split.finish(context, resumed, "Done")

  let #(key, claim) =
    support.open_and_claim(context, support.fresh("default-lead"))
  let default =
    support.Turn(
      support.text_of(claim, "turn_id"),
      support.text_of(claim, "token"),
      key,
    )
  let part = split.part(support.fresh("Part"), "person/local/" <> other)
  assert string.contains(
    send_support.content(split.split(context, default, [part])),
    "a different personal agent",
  )
  assert !string.contains(claim, scope <> "/" <> other)
  split.finish(context, default, "Done")
}

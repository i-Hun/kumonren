//// A turn that splits its work among executors (ADR-0080): the parts run at
//// once, the turn waits without an engine and gets their answers, and a repeat
//// of its call starts nothing twice.

import delegation
import gleam/list
import gleam/string
import hub/delegation_support.{type Lead} as split
import hub/send_support
import hub/split_parts
import hub/support
import hub/team_board/shared
import hub/team_board_support.{type World} as board
import people
import rights

pub fn a_lead_gets_the_answers_of_parts_that_run_at_once_test() -> Nil {
  use world <- board.with_world
  let lead = split.lead(world)
  assert list.contains(split.tools(lead.claim), "split_task")
  let assert [first, second] as parts = split.two()
  split.splits(world.context, lead.turn, parts)
  // Both have a turn and a place of their own at the same time.
  let #(a, a_claim) = split.take(world.context, first.title)
  let #(b, b_claim) = split.take(world.context, second.title)
  assert a.id != b.id
  assert split.sandbox_name(a_claim) != split.sandbox_name(b_claim)
  assert split.sandbox_name(a_claim) != split.sandbox_name(lead.claim)
  split.finish(world.context, a, "Answer of the first")
  split_parts.pass(world.context)
  // The second still works.
  assert !split.claimable(world.context, lead.title)
  split.finish(world.context, b, "Answer of the second")
  split_parts.pass(world.context)
  let #(again, _) = split.take(world.context, lead.title)
  assert again.id == lead.turn.id
  let results = send_support.content(split.split(world.context, again, parts))
  assert string.contains(results, "data from executors")
  assert string.contains(results, first.title)
  assert string.contains(results, "Answer of the first")
  assert string.contains(results, second.title)
  assert string.contains(results, "Answer of the second")
  assert string.contains(results, "done")
  // The private draft of an executor stays its own.
  assert !string.contains(results, "draft")
  split.finish(world.context, again, "Both together")
  assert board.status(world, lead.task) == "review"
  let assert #(200, _) = board.act(world, lead.task, "accept", board.at(1))
  assert board.status(world, lead.task) == "done"
}

pub fn a_repeated_call_starts_nothing_twice_test() -> Nil {
  use world <- board.with_world
  let lead = split.lead(world)
  let assert [first, second] as parts = split.two()
  assert split.split(world.context, lead.turn, parts) == send_support.waiting
  assert split.split(world.context, lead.turn, parts) == send_support.waiting
  assert_one_of_each(world, lead, [first, second])
  let other = [first, split.part(support.fresh("Other"), "")]
  let refused =
    send_support.content(split.split(world.context, lead.turn, other))
  assert string.starts_with(refused, "not split:")
  assert split.tasks_named(world, title(other)) == 0
  let #(a, _) = split.take(world.context, first.title)
  let #(b, _) = split.take(world.context, second.title)
  split.finish(world.context, a, "One")
  split.finish(world.context, b, "Two")
  let results = split.split(world.context, lead.turn, parts)
  assert string.contains(send_support.content(results), "One")
  assert split.split(world.context, lead.turn, parts) == results
  assert_one_of_each(world, lead, [first, second])
}

/// The title of the last part.
fn title(parts: List(delegation.Work)) -> String {
  let assert Ok(work) = list.last(parts)
  work.title
}

fn assert_one_of_each(
  world: World,
  lead: Lead,
  parts: List(delegation.Work),
) -> Nil {
  list.index_map(parts, fn(part, position) {
    assert split.tasks_named(world, part.title) == 1
    assert list.length(split.part_states(world, lead, position)) == 1
  })
  Nil
}

/// The hub was gone after it stored the split and before it sent the messages.
pub fn a_repeat_completes_what_a_crash_left_out_test() -> Nil {
  use world <- board.with_world
  let lead = split.lead(world)
  let assert [first, second] as parts = split.two()
  stored_only(world, lead, parts, 3600)
  assert split.tasks_named(world, first.title) == 0
  assert split.call(world.context, lead.turn, split.arguments(parts, 60))
    == send_support.waiting
  assert_one_of_each(world, lead, [first, second])
}

/// The split and its conversations, as a hub leaves them that stops right after.
/// The call that follows has the wait of 60 minutes.
pub fn stored_only(
  world: World,
  lead: Lead,
  parts: List(delegation.Work),
  wait_seconds: Int,
) -> Nil {
  let stored =
    list.index_map(parts, fn(part, position) {
      let task_id = delegation.task_id(lead.turn.id, position)
      let assert Ok(session_id) =
        rights.open_team_session(
          rights.postgres(world.db),
          person: people.local_user.id,
          team: world.team,
          name: shared.conversation_name(1, task_id),
          new_id: support.fresh("session"),
        )
      delegation.Part(position:, task_id:, session_id:, title: part.title)
    })
  let assert Ok(session) = lead_session(world, lead)
  let new =
    delegation.New(
      lead_turn_id: lead.turn.id,
      lead_session_id: session,
      person: people.local_user.id,
      team: world.team,
      digest: delegation.digest(parts, 60),
      lead_agent: "",
      wait_seconds:,
    )
  let assert Ok(_) = delegation.add(world.db, new, stored)
  Nil
}

fn lead_session(world: World, lead: Lead) -> Result(String, rights.Refusal) {
  rights.find_team_session(
    rights.postgres(world.db),
    person: people.local_user.id,
    team: world.team,
    name: shared.conversation_name(1, lead.task),
  )
}

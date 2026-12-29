//// A turn that splits its work among executors: the parts run at
//// once, the turn waits without an engine and gets their answers, and a repeat
//// of its call starts nothing twice.

import delegation
import gleam/erlang/process
import gleam/list
import gleam/option.{Some}
import gleam/string
import history
import hub/delegation_support.{type Lead} as split
import hub/history_wire
import hub/send_support
import hub/split_parts
import hub/support
import hub/team_board/shared
import hub/team_board_support.{type World} as board
import people
import rights

pub fn one_or_many_parts_use_the_same_board_test() -> Nil {
  use world <- board.with_world
  let lead = split.lead(world)
  let single = [split.part(support.fresh("Single"), "")]
  assert split.split(world.context, lead.turn, single) == send_support.waiting
  assert_one_of_each(world, lead, single)
  let another = split.lead(world)
  let many = [
    split.part(support.fresh("Fifth"), ""),
    ..list.append(split.two(), split.two())
  ]
  assert split.split(world.context, another.turn, many) == send_support.waiting
  assert_one_of_each(world, another, many)
}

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

pub fn concurrent_replays_start_one_task_and_turn_per_part_test() -> Nil {
  use world <- board.with_world
  let lead = split.lead(world)
  let parts = split.two()
  let replies = process.new_subject()
  let calls = list.repeat(Nil, 4)
  list.each(calls, fn(_) {
    use <- process.spawn
    process.send(replies, split.split(world.context, lead.turn, parts))
  })
  let seen =
    list.map(calls, fn(_) {
      let assert Ok(reply) = process.receive(replies, 20_000)
      reply
    })
  assert_one_of_each(world, lead, parts)
  assert list.contains(seen, send_support.waiting)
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

pub fn an_old_held_call_keeps_its_parts_and_a_later_call_gets_new_ones_test() -> Nil {
  use world <- board.with_world
  let context = world.context
  let lead = split.lead(world)
  let assert [first, second] as parts = split.two()
  store(world, lead, parts, 3600, False, "")
  let assert Ok(Some(old)) = delegation.find(world.database, lead.turn.id, "")
  let call = history.ToolCall("split", "split_task", split.arguments(parts, 60))
  let journal =
    history_wire.journal([
      history.Recorded(1, history.Said(history.User("Delegate both"))),
      history.Recorded(2, history.Said(history.ModelReply("", "", [call]))),
      history.Recorded(3, history.CallStarted(call.id)),
      history.Recorded(4, history.CallHeld(call.id)),
    ])
  let assert #(200, _) =
    support.call(context, lead.turn, lead.turn.token, "events", "held", [
      #("events", journal),
    ])
  let conflict = split.split(context, lead.turn, split.two())
  assert string.starts_with(send_support.content(conflict), "not split:")
  let assert #(200, _) = send_support.wait(context, lead.turn)
  split_parts.pass(context)
  let #(again, _) = split.take(context, lead.title)
  split.splits(context, again, parts)
  let assert Ok(Some(bound)) =
    delegation.find(world.database, again.id, "split")
  assert bound.parts == old.parts
  let #(a, claim) = split.take(context, first.title)
  assert string.contains(claim, first.instructions)
  let #(b, _) = split.take(context, second.title)
  split.finish(context, a, "Earlier")
  split.finish(context, b, "Also earlier")
  split_parts.pass(context)
  let #(resumed, _) = split.take(context, lead.title)
  let original = split.split(context, resumed, parts)
  assert string.contains(send_support.content(original), "Earlier")
  let next = split.named(context, resumed, "next", split.arguments(parts, 60))
  assert next == send_support.waiting
  assert split.tasks_named(world, first.title) == 2
  assert split.split(context, resumed, parts) == original
  let #(c, _) = split.take(context, first.title)
  let #(d, _) = split.take(context, second.title)
  split.finish(context, c, "Later")
  split.finish(context, d, "Also later")
  let report = split.named(context, resumed, "next", split.arguments(parts, 60))
  assert string.contains(send_support.content(report), "Later")
  assert !string.contains(send_support.content(report), "Earlier")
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

pub fn recovery_checks_all_unstarted_parts_before_starting_any_test() -> Nil {
  use world <- board.with_world
  let lead = split.lead(world)
  let first = split.part(support.fresh("First"), "")
  let second =
    split.part(support.fresh("Second"), "company/" <> support.fresh("gone"))
  let parts = [first, second]
  stored_only(world, lead, parts, 3600)
  let reply = send_support.content(split.split(world.context, lead.turn, parts))
  assert string.starts_with(reply, "not split:")
  assert string.contains(reply, second.title)
  split_parts.pass(world.context)
  store(world, lead, parts, 3600, True, "background")
  assert split_parts.refresh(world.context, lead.turn.id) == Ok(Nil)
  assert split.tasks_named(world, first.title) == 0
  assert split.tasks_named(world, second.title) == 0
}

/// The split and its conversations, as a hub leaves them that stops right after.
/// The call that follows has the wait of 60 minutes.
pub fn stored_only(
  world: World,
  lead: Lead,
  parts: List(delegation.Work),
  wait_seconds: Int,
) -> Nil {
  store(world, lead, parts, wait_seconds, False, "split")
}

pub fn store(
  world: World,
  lead: Lead,
  parts: List(delegation.Work),
  wait_seconds: Int,
  background: Bool,
  call_id: String,
) -> Nil {
  let stored =
    list.index_map(parts, fn(part, position) {
      let task_id = delegation.task_id(lead.turn.id, call_id, position)
      let assert Ok(session_id) =
        rights.open_team_session(
          rights.postgres(world.database),
          person: people.local_user.id,
          team: world.team,
          name: shared.conversation_name(1, task_id),
          new_id: support.fresh("session"),
        )
      let instructions = case call_id {
        "" -> ""
        _ -> part.instructions
      }
      delegation.Part(
        position:,
        task_id:,
        session_id:,
        title: part.title,
        instructions:,
        agent: case call_id {
          "" -> ""
          _ -> part.agent
        },
      )
    })
  let assert Ok(session) = lead_session(world, lead)
  let new =
    delegation.New(
      lead_turn_id: lead.turn.id,
      call_id:,
      background:,
      lead_session_id: session,
      person: people.local_user.id,
      team: world.team,
      digest: delegation.digest(parts, 60),
      lead_agent: "",
      lead_model: support.text_of(lead.claim, "model"),
      wait_seconds:,
    )
  let assert Ok(_) = delegation.add(world.database, new, stored)
  Nil
}

fn lead_session(world: World, lead: Lead) -> Result(String, rights.Refusal) {
  rights.find_team_session(
    rights.postgres(world.database),
    person: people.local_user.id,
    team: world.team,
    name: shared.conversation_name(1, lead.task),
  )
}

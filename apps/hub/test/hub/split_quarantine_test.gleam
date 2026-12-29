import audit
import delegation
import gleam/option.{Some}
import gleam/string
import hub/automation_quarantine_test as quarantine
import hub/delegation_support as split
import hub/send_support
import hub/split_parts
import hub/split_task_test
import hub/support
import hub/team_board/shared
import hub/team_board_support as board
import sessions
import task_assignments
import tasks

pub fn a_stored_split_ends_only_the_refused_executor_even_on_replay_test() -> Nil {
  stored(False, False, "split")
}

pub fn a_bound_part_stays_stopped_if_both_decisions_precede_claim_test() -> Nil {
  stored(True, True, "split")
}

pub fn recovery_and_replay_respect_release_before_card_creation_test() -> Nil {
  stored(True, False, "split")
}

pub fn a_migrated_split_cannot_restore_a_stopped_agent_from_held_arguments_test() -> Nil {
  stored(True, False, "")
}

fn stored(across_release: Bool, bound: Bool, call_id: String) -> Nil {
  use world <- board.with_world
  let name = quarantine.publish(world)
  let lead = split.lead(world)
  let bad = split.part(support.fresh("Bad"), "company/" <> name)
  let good = split.part(support.fresh("Good"), "")
  let parts = [bad, good]
  split_task_test.store(world, lead, parts, 3600, False, call_id)
  let assert Ok(Some(saved)) =
    delegation.find(world.database, lead.turn.id, call_id)
  let assert [specialist, _] = saved.parts
  let task = specialist.task_id
  let no_specialist_session = fn() {
    assert sessions.read_session(world.context.turns, specialist.session_id)
      == Error(sessions.UnknownSession)
  }
  let team = shared.new(world.context, world.team, audit.Engine)
  case across_release, bound {
    True, False -> {
      quarantine.change(world, name, True)
      quarantine.change(world, name, False)
      split_parts.pass(world.context)
      no_specialist_session()
    }
    True, True -> {
      let assert Ok(_) =
        tasks.create(
          team.store,
          board_id: shared.id(team),
          task_id: task,
          title: bad.title,
          body: "Pending",
          acceptance: task_assignments.no_review,
          parents: [],
          assignee: Some(shared.agent),
        )
      let _ = quarantine.choose(world, task, name)
      quarantine.change(world, name, True)
      quarantine.change(world, name, False)
      assert split.split(world.context, lead.turn, parts)
        == send_support.waiting
      no_specialist_session()
    }
    False, _ -> quarantine.change(world, name, True)
  }
  assert split.split(world.context, lead.turn, parts) == send_support.waiting
  no_specialist_session()
  assert board.status(world, task) == "blocked"
  case across_release {
    True -> Nil
    False -> quarantine.change(world, name, False)
  }
  let #(turn, _) = split.take(world.context, good.title)
  split.finish(world.context, turn, "Good result")
  let result =
    send_support.content(split.split(world.context, lead.turn, parts))
  assert string.contains(result, "Good result")
  assert string.contains(result, "stopped")
  no_specialist_session()
  assert board.status(world, task) == "blocked"
  split.finish(world.context, lead.turn, "One part stopped")
}

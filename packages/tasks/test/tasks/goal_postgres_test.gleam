//// The run plan of a card, its deferred start and the cycles of its attempts.

import gleam/list
import gleam/option.{None, Some}
import pog
import task_assignments
import task_goals
import tasks
import tasks/database

pub fn a_card_without_a_plan_is_classic_test() -> Nil {
  use connection, goals, task, _ <- with_card
  assert task_goals.plan(goals, task) == Ok(task_goals.classic())
  let _ = connection
  Nil
}

pub fn a_goal_is_written_only_before_the_start_test() -> Nil {
  use _, goals, task, store <- with_card
  let goal = goal(task_goals.Command("make test"))
  assert task_goals.set_goal(goals, task, Some(goal)) == Ok(Nil)
  let assert Ok(plan) = task_goals.plan(goals, task)
  assert plan.goal == Some(goal)
  assert task_goals.set_goal(goals, task, None) == Ok(Nil)
  let assert Ok(plan) = task_goals.plan(goals, task)
  assert plan.goal == None
  let assert Ok(_) = claim(store, task)
  assert task_goals.set_goal(goals, task, Some(goal)) == Error(tasks.NotAllowed)
}

pub fn a_goal_out_of_range_is_refused_test() -> Nil {
  use _, goals, task, _ <- with_card
  let good = goal(task_goals.Judge)
  let refused = fn(goal, field) {
    assert task_goals.set_goal(goals, task, Some(goal))
      == Error(tasks.Invalid(field))
  }
  refused(task_goals.Goal(..good, criterion: " "), "criterion")
  refused(task_goals.Goal(..good, max_cycles: 0), "max_cycles")
  refused(task_goals.Goal(..good, max_cycles: 101), "max_cycles")
  refused(task_goals.Goal(..good, budget_micro: Some(0)), "budget_micro")
  refused(task_goals.Goal(..good, deadline: Some(-1)), "deadline")
  refused(
    task_goals.Goal(..good, check: task_goals.Command("")),
    "check_command",
  )
}

pub fn a_due_start_is_listed_until_it_is_cleared_test() -> Nil {
  use _, goals, task, _ <- with_card
  assert task_goals.schedule(goals, task, at: 100, by: "bo") == Ok(Nil)
  let mine = fn(now) {
    let assert Ok(due) = task_goals.due(goals, now:)
    list.filter(due, fn(due) { due.task_id == task })
  }
  assert mine(99) == []
  let assert [due] = mine(100)
  assert due.by == "bo" && due.at == 100
  assert task_goals.unschedule(goals, task, note: "refused") == Ok(Nil)
  assert mine(100) == []
  let assert Ok(plan) = task_goals.plan(goals, task)
  assert plan.start == None && plan.note == Some("refused")
}

pub fn a_cycle_keeps_its_first_message_and_verdict_test() -> Nil {
  use _, goals, task, store <- with_card
  let assert Ok(_) = claim(store, task)
  let key = task_goals.Key(task_id: task, claim_no: 1, cycle_no: 1)
  let session = database.fresh("session")
  assert task_goals.open_cycle(goals, key, session) == Ok(Nil)
  assert task_goals.open_cycle(goals, key, "other") == Ok(Nil)
  assert task_goals.sent(goals, key, 3, replaces: None) == Ok(Nil)
  assert task_goals.sent(goals, key, 9, replaces: None) == Ok(Nil)
  let judged =
    task_goals.Judged(
      turn_id: "turn",
      verdict: task_goals.Failed,
      gaps: "one test is red",
      evidence_digest: "d",
      command: Some(task_goals.CommandResult(1, "FAIL")),
      judge_cost_micro: 0,
    )
  assert task_goals.judge(goals, key, judged) == Ok(Nil)
  assert task_goals.judge(
      goals,
      key,
      task_goals.Judged(..judged, verdict: task_goals.Passed),
    )
    == Ok(Nil)
  let assert Ok([cycle]) = task_goals.cycles(goals, task)
  assert cycle.session_id == session
  assert cycle.message_sequence == Some(3)
  assert cycle.judged == Some(judged)
  assert task_goals.latest_in(goals, session) == Ok(Some(#(key, Some(3))))
}

pub fn the_last_report_of_a_command_wins_test() -> Nil {
  use _, goals, _, _ <- with_card
  let turn = database.fresh("turn")
  assert task_goals.command_result(goals, turn) == Ok(None)
  let first = task_goals.CommandResult(1, "no")
  let second = task_goals.CommandResult(0, "yes")
  assert task_goals.save_command(goals, turn, Some(first)) == Ok(Nil)
  assert task_goals.save_command(goals, turn, Some(second)) == Ok(Nil)
  assert task_goals.command_result(goals, turn) == Ok(Some(second))
}

fn goal(check: task_goals.Check) -> task_goals.Goal {
  task_goals.Goal(
    criterion: "All tests pass",
    check:,
    max_cycles: 20,
    budget_micro: Some(500),
    deadline: None,
  )
}

fn claim(
  store: tasks.Store,
  task: String,
) -> Result(tasks.Lease, tasks.Refusal) {
  tasks.claim(
    store,
    board_id: "team/" <> task,
    task_id: task,
    worker_id: "agent/bo",
    claim_key: task,
    ttl_seconds: 60,
    assignee: None,
  )
}

fn with_card(
  run: fn(pog.Connection, task_goals.Store, String, tasks.Store) -> Nil,
) -> Nil {
  use connection <- database.with_db
  let store = tasks.postgres(connection)
  let task = database.fresh("goal")
  let assert Ok(_) = database.create(store, "team/" <> task, task, [])
  run(connection, task_goals.postgres(connection), task, store)
}

pub fn the_running_goals_are_listed_without_the_other_running_cards_test() -> Nil {
  use _, goals, task, store <- with_card
  let plain = database.fresh("plain")
  let assert Ok(_) = database.create(store, "team/" <> plain, plain, [])
  let waiting = database.fresh("waiting")
  let assert Ok(_) = database.create(store, "team/" <> waiting, waiting, [])
  list.each([task, waiting], fn(id) {
    assert task_goals.set_goal(goals, id, Some(goal(task_goals.Judge)))
      == Ok(Nil)
  })
  let assignee = database.fresh("agent")
  let worker = Some(assignee)
  list.each([task, plain, waiting], fn(id) {
    assert database.assign(
        store,
        "team/" <> id,
        id,
        0,
        worker,
        task_assignments.no_review,
      )
      == Ok(tasks.Applied)
  })
  let start = fn(id) {
    let assert Ok(_) =
      tasks.claim(
        store,
        board_id: "team/" <> id,
        task_id: id,
        worker_id: "agent/bo",
        claim_key: id,
        ttl_seconds: 60,
        assignee: worker,
      )
  }
  let _ = start(task)
  let _ = start(plain)
  let running = task_assignments.running(
    store,
    assignee:,
    lease_seconds: 60,
    goals: _,
  )
  assert running(True) == Ok([#("team/" <> task, task, None)])
  let assert Ok([_, _]) = running(False)
  Nil
}

/// Also when the hub died before it removed the schedule.
pub fn a_card_that_was_started_since_is_not_due_test() -> Nil {
  use _, goals, task, store <- with_card
  assert task_goals.schedule(goals, task, at: 100, by: "bo") == Ok(Nil)
  let assert Ok(lease) = claim(store, task)
  let assert Ok(_) =
    tasks.release(
      store,
      board_id: "team/" <> task,
      task_id: task,
      claim_no: lease.claim_no,
    )
  let assert Ok(due) = task_goals.due(goals, now: 100)
  assert !list.any(due, fn(due) { due.task_id == task })
}

pub fn a_start_that_failed_goes_behind_the_others_test() -> Nil {
  use connection, goals, first, store <- with_card
  let second = database.fresh("goal")
  let assert Ok(_) = database.create(store, "team/" <> second, second, [])
  assert task_goals.schedule(goals, first, at: 10, by: "bo") == Ok(Nil)
  assert task_goals.schedule(goals, second, at: 20, by: "bo") == Ok(Nil)
  let order = fn() {
    let assert Ok(due) = task_goals.due(goals, now: 100)
    list.filter_map(due, fn(due) {
      case due.task_id == first || due.task_id == second {
        True -> Ok(due.task_id)
        False -> Error(Nil)
      }
    })
  }
  assert order() == [first, second]
  assert task_goals.defer(goals, first, note: "failed", now: 100) == Ok(Nil)
  assert order() == [second, first]
  let assert Ok(plan) = task_goals.plan(goals, first)
  assert plan.note == Some("failed")
  let _ = connection
  Nil
}

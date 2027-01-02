//// A card with a goal: the hub checks each result, sends the gaps back into the
//// same conversation and stops for a reason that people can read.

import gleam/erlang/process
import gleam/json
import gleam/option.{None, Some}
import gleam/string
import hub/autonomy
import hub/context.{Context}
import hub/goal_support as goal
import hub/key_support
import hub/support
import hub/team_board_support.{type World, World} as board
import hub/webhook_support
import models
import people
import sessions

pub fn a_command_goal_fails_is_fixed_and_passes_test() -> Nil {
  use world <- board.with_world
  let #(id, criterion) = goal.started(world, [goal.command()])
  let #(turn, _) = goal.take(world, criterion)
  let #(_, claimed) = support.claim(world.context, turn.claim_key)
  assert string.contains(claimed, "\"check\":{\"command\":\"make test\"")
  assert !string.contains(claimed, "\"blocked_prefix\"")
  goal.finish(world, turn, "Done", goal.exited(1, "one test is red"))
  // Its turn is done, but a look at the board does not finish it.
  assert board.status(world, id) == "running"
  goal.pass(world)
  assert board.status(world, id) == "running"
  let #(turn, message) = goal.take(world, criterion)
  assert string.contains(message, "exited with code 1")
  assert string.contains(message, "one test is red")
  goal.finish(world, turn, "Fixed", goal.exited(0, "green"))
  goal.pass(world)
  assert board.status(world, id) == "review"
  assert goal.verdicts(world, id) == ["failed", "passed"]
  assert string.contains(board.read(world, id), "\"cost_micro\":")
  assert goal.messages(world, id) == 2
}

pub fn a_persons_goal_with_full_autonomy_ends_only_on_pass_and_tells_no_program_test() -> Nil {
  use world <- board.with_world
  let context = webhook_support.hub(world.database, "hooks.example.com")
  let context =
    Context(..support.with_sandboxes(context), autonomy: autonomy.Full)
  let world = World(..world, context:)
  let key = key_support.key(context, people.local_user.id)
  let assert #(200, _) =
    support.send(context, webhook_support.turn_on(key.id, webhook_support.url))
  let #(id, criterion) = goal.started(world, [goal.command()])
  let #(first, _) = goal.take(world, criterion)
  goal.finish(world, first, "Draft", goal.exited(1, "red"))
  assert board.status(world, id) == "running"
  goal.pass(world)
  let #(second, _) = goal.take(world, criterion)
  assert first.id != second.id
  goal.finish(world, second, "Fixed", goal.exited(0, "green"))
  goal.pass(world)
  assert board.status(world, id) == "done"
  assert webhook_support.told(context, key.id) == []
  key_support.revoke(context, key)
}

pub fn a_judged_team_goal_retries_a_blocked_answer_and_passes_test() -> Nil {
  use world <- board.with_world
  let sends = process.new_subject()
  let world =
    goal.judged_by(world, [goal.not_met("no sources"), goal.met()], sends)
  let #(id, criterion) = goal.started(world, [])
  let #(turn, _) = goal.take(world, criterion)
  let #(_, claimed) = support.claim(world.context, turn.claim_key)
  assert !string.contains(claimed, "\"check\"")
  goal.finish(world, turn, "Blocked: no sources", [])
  goal.pass(world)
  let #(turn, message) = goal.take(world, criterion)
  assert string.contains(message, "no sources")
  goal.finish(world, turn, "With sources", [])
  goal.pass(world)
  goal.pass(world)
  assert board.status(world, id) == "review"
  assert goal.verdicts(world, id) == ["failed", "passed"]
  assert support.count(sends) == 2
}

pub fn an_unreachable_goal_ends_at_the_cycle_limit_test() -> Nil {
  use world <- board.with_world
  let limit = #("max_cycles", json.int(2))
  let #(id, criterion) = goal.started(world, [goal.command(), limit])
  cycle(world, criterion, "first")
  cycle(world, criterion, "second")
  assert board.status(world, id) == "blocked"
  assert string.contains(goal.reason(world, id), "limit of 2 cycles")
  goal.pass(world)
  assert goal.messages(world, id) == 2
  // A new attempt has its own count of cycles.
  let assert #(200, _) =
    board.act(world, id, "unblock", board.at(board.revision(world, id)))
  let assert #(200, _) =
    board.act(world, id, "start", board.at(board.revision(world, id)))
  cycle(world, criterion, "third")
  assert board.status(world, id) == "running"
}

pub fn the_same_output_in_three_cycles_is_no_progress_test() -> Nil {
  use world <- board.with_world
  let #(id, criterion) = goal.started(world, [goal.command()])
  cycle(world, criterion, "same")
  cycle(world, criterion, "same")
  assert board.status(world, id) == "running"
  cycle(world, criterion, "same")
  assert board.status(world, id) == "blocked"
  assert string.starts_with(goal.reason(world, id), "goal: no progress")
}

pub fn the_same_result_twice_is_no_progress_and_is_judged_once_test() -> Nil {
  use world <- board.with_world
  let sends = process.new_subject()
  let world = goal.judged_by(world, [goal.not_met("more")], sends)
  let #(id, criterion) = goal.started(world, [])
  cycle(world, criterion, "")
  cycle(world, criterion, "")
  assert board.status(world, id) == "blocked"
  assert string.starts_with(goal.reason(world, id), "goal: no progress")
  assert support.count(sends) == 1
}

pub fn an_unreadable_judge_is_not_success_test() -> Nil {
  use world <- board.with_world
  let sends = process.new_subject()
  let world = goal.judged_by(world, ["Yes, it is met."], sends)
  let #(id, criterion) = goal.started(world, [])
  cycle(world, criterion, "")
  assert board.status(world, id) == "blocked"
  assert string.starts_with(goal.reason(world, id), "goal: unreadable judge")
  assert goal.verdicts(world, id) == ["unreadable"]
}

pub fn a_missing_check_is_not_success_test() -> Nil {
  use world <- board.with_world
  let #(id, criterion) = goal.started(world, [goal.command()])
  let #(turn, _) = goal.take(world, criterion)
  goal.finish(world, turn, "Done", [])
  goal.pass(world)
  assert board.status(world, id) == "blocked"
  assert goal.verdicts(world, id) == ["check_missing"]
}

pub fn the_budget_of_the_card_stops_the_loop_test() -> Nil {
  use world <- board.with_world
  let sends = process.new_subject()
  let world = goal.judged_by(world, [goal.not_met("more")], sends)
  let #(id, criterion) = goal.started(world, [#("budget_micro", json.int(1))])
  cycle(world, criterion, "")
  assert board.status(world, id) == "blocked"
  assert string.contains(goal.reason(world, id), "budget")
  assert goal.messages(world, id) == 1
}

pub fn a_passed_deadline_stops_a_running_turn_test() -> Nil {
  use world <- board.with_world
  let #(id, criterion) =
    goal.started(world, [goal.command(), #("deadline", json.int(1))])
  let #(turn, _) = goal.take(world, criterion)
  goal.pass(world)
  assert board.status(world, id) == "blocked"
  assert string.contains(goal.reason(world, id), "deadline")
  let assert #(409, stopped) =
    support.call(world.context, turn, turn.token, "renew", "renew", [])
  assert string.contains(stopped, "turn_stopped")
  let assert #(200, _) =
    support.call(world.context, turn, turn.token, "stopped", "stopped", [])
  Nil
}

pub fn a_stop_between_cycles_starts_no_further_cycle_test() -> Nil {
  use world <- board.with_world
  let #(id, criterion) = goal.started(world, [goal.command()])
  let #(turn, _) = goal.take(world, criterion)
  goal.finish(world, turn, "Done", goal.exited(1, "red"))
  let assert #(200, _) = board.act(world, id, "stop", board.at(1))
  goal.pass(world)
  assert board.status(world, id) == "ready"
  assert goal.messages(world, id) == 1
}

pub fn a_stop_during_a_later_cycle_stops_its_turn_test() -> Nil {
  use world <- board.with_world
  let #(id, criterion) = goal.started(world, [goal.command()])
  cycle(world, criterion, "red")
  let #(turn, _) = goal.take(world, criterion)
  let assert #(200, _) = board.act(world, id, "stop", board.at(1))
  let assert #(200, _) =
    support.call(world.context, turn, turn.token, "stopped", "stopped", [])
  assert board.status(world, id) == "ready"
  goal.pass(world)
  assert goal.messages(world, id) == 2
}

pub fn a_turn_that_waits_for_approval_gets_no_message_test() -> Nil {
  use world <- board.with_world
  let #(id, criterion) = goal.started(world, [goal.command()])
  let #(turn, _) = goal.take(world, criterion)
  let assert Ok(Nil) = sessions.wait_claim(world.database, turn.id, 1, None)
  goal.pass(world)
  goal.pass(world)
  assert board.status(world, id) == "running"
  assert goal.messages(world, id) == 1
  let assert #(200, _) = board.act(world, id, "cancel", [])
  Nil
}

pub fn a_classic_card_is_never_judged_test() -> Nil {
  use world <- board.with_world
  let sends = process.new_subject()
  let world = goal.judged_by(world, [], sends)
  let title = support.fresh("Classic")
  let id = board.added(world, title, "agent")
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  let #(turn, _) = goal.take(world, title)
  goal.finish(world, turn, "Done", [])
  goal.pass(world)
  let body = board.read(world, id)
  assert board.text(body, ["task", "status"]) == "review"
  assert board.text(body, ["plan", "mode"]) == "classic"
  assert support.count(sends) == 0
}

pub fn an_invalid_plan_is_refused_test() -> Nil {
  use world <- board.with_world
  let url = board.board_path(world.team)
  let create = fn(assignee, plan) {
    board.post(world, url, support.fresh("k"), [
      #("title", json.string("Plan")),
      #("assignee", json.string(assignee)),
      #("plan", json.object(plan)),
    ]).0
  }
  let classic = #("mode", json.string("classic"))
  let goal_mode = #("mode", json.string("goal"))
  let criterion = #("criterion", json.string("x"))
  assert create("agent", [goal_mode]) == 422
  assert create("agent", [classic, criterion]) == 422
  assert create("agent", [goal_mode, criterion, #("max_cycles", json.int(0))])
    == 422
  assert create("local", [goal_mode, criterion]) == 422
}

pub fn a_plan_changes_only_before_the_start_test() -> Nil {
  use world <- board.with_world
  let title = support.fresh("Later goal")
  let id = board.added(world, title, "agent")
  let plan = [
    #("revision", json.int(0)),
    #(
      "plan",
      json.object([
        #("mode", json.string("goal")),
        #("criterion", json.string("Green")),
      ]),
    ),
  ]
  let assert #(200, _) = board.act(world, id, "plan", plan)
  assert board.text(board.read(world, id), ["plan", "mode"]) == "goal"
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  let assert #(409, _) =
    board.act(world, id, "plan", [
      #("revision", json.int(1)),
      #("plan", json.object([#("mode", json.string("classic"))])),
    ])
  Nil
}

pub fn a_deferred_start_starts_once_test() -> Nil {
  use world <- board.with_world
  let title = support.fresh("Later")
  let id = board.added(world, title, "agent")
  let at = [#("revision", json.int(0)), #("start_at", json.int(1))]
  let assert #(200, _) = board.act(world, id, "schedule", at)
  // Two hubs look at the same moment, and then one of them again.
  twice(world)
  goal.pass(world)
  assert board.status(world, id) == "running"
  assert board.revision(world, id) == 1
  assert goal.messages(world, id) == 1
}

pub fn a_start_beyond_the_column_is_refused_test() -> Nil {
  use world <- board.with_world
  let id = board.added(world, "Far", "agent")
  let at = [
    #("revision", json.int(0)),
    #("start_at", json.int(9_223_372_036_854_775_808)),
  ]
  let assert #(422, body) = board.act(world, id, "schedule", at)
  assert string.contains(body, "invalid_start_at")
}

pub fn a_stop_removes_the_schedule_test() -> Nil {
  use world <- board.with_world
  let id = board.added(world, "Never", "agent")
  let at = [#("revision", json.int(0)), #("start_at", json.int(1))]
  let assert #(200, _) = board.act(world, id, "schedule", at)
  let assert #(200, _) = board.act(world, id, "stop", board.at(0))
  goal.pass(world)
  assert board.status(world, id) == "ready"
}

pub fn a_member_who_left_starts_nothing_later_test() -> Nil {
  use world <- board.with_world
  let id = board.added(world, "Gone", "agent")
  let at = [#("revision", json.int(0)), #("start_at", json.int(1))]
  let assert #(200, _) = board.act_as(world, world.bo, id, "schedule", at)
  board.leave(world, world.bo.id)
  goal.pass(world)
  assert board.status(world, id) == "ready"
  assert string.contains(board.read(world, id), "may not start")
}

pub fn a_failed_judge_is_not_success_test() -> Nil {
  use world <- board.with_world
  let refusing =
    models.provider(fn(_) {
      Error(models.Interrupted(models.Refused(400, models.NotAsked)))
    })
  let context = Context(..world.context, provider: Some(refusing))
  let world = World(..world, context:)
  let #(id, criterion) = goal.started(world, [])
  cycle(world, criterion, "")
  assert board.status(world, id) == "blocked"
  assert string.starts_with(goal.reason(world, id), "goal: the judge failed")
  assert goal.verdicts(world, id) == ["judge_failed"]
}

pub fn a_turn_that_spends_the_budget_is_stopped_while_it_runs_test() -> Nil {
  use world <- board.with_world
  let sends = process.new_subject()
  let world = goal.judged_by(world, ["thinking"], sends)
  let #(id, criterion) =
    goal.started(world, [goal.command(), #("budget_micro", json.int(1))])
  let #(turn, _) = goal.take(world, criterion)
  let assert #(200, _) =
    support.call(
      world.context,
      turn,
      turn.token,
      "model-calls",
      "model-1",
      support.model_body(support.model),
    )
  goal.pass(world)
  assert board.status(world, id) == "blocked"
  assert string.contains(goal.reason(world, id), "budget")
  let assert #(200, _) =
    support.call(world.context, turn, turn.token, "stopped", "stopped", [])
  Nil
}

pub fn two_hubs_send_one_message_for_a_cycle_test() -> Nil {
  use world <- board.with_world
  let #(id, criterion) = goal.started(world, [goal.command()])
  let #(turn, _) = goal.take(world, criterion)
  goal.finish(world, turn, "Done", goal.exited(1, "red"))
  twice(world)
  assert goal.messages(world, id) == 2
  let assert #(200, _) = board.act(world, id, "cancel", [])
  Nil
}

/// Two passes at the same time.
fn twice(world: World) -> Nil {
  let done = process.new_subject()
  let pass = fn() {
    goal.pass(world)
    process.send(done, Nil)
  }
  process.spawn(pass)
  process.spawn(pass)
  let assert Ok(Nil) = process.receive(done, 30_000)
  let assert Ok(Nil) = process.receive(done, 30_000)
  Nil
}

/// The engine does one cycle and the hub checks it.
fn cycle(world: World, criterion: String, output: String) -> Nil {
  let #(turn, _) = goal.take(world, criterion)
  let check = case output {
    "" -> []
    output -> goal.exited(1, output)
  }
  goal.finish(world, turn, "Done", check)
  goal.pass(world)
}

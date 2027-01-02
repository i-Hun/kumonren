//// A Stop of a person while the result of a personal card is checked: nothing
//// works on the card until the person starts it again.

import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/string
import hub/context.{Context}
import hub/goal_support as goal
import hub/support
import hub/team_board/settle
import hub/team_board_support.{type World} as board
import models
import people
import tasks

const root = "/api/v1/board"

fn created(
  world: World,
  check: List(#(String, json.Json)),
) -> #(String, String) {
  let criterion = support.fresh("Criterion")
  let #(status, made) =
    board.post(world, root, support.fresh("goal"), [
      #("title", json.string("Checked work")),
      #("assignee", json.string("agent")),
      #("model", json.string(support.model)),
      #(
        "check",
        json.object([
          #("by", json.string("automatic")),
          #("criterion", json.string(criterion)),
          ..check
        ]),
      ),
    ])
  assert status == 200
  goal.pass(world)
  #(board.text(made, ["task", "id"]), criterion)
}

fn act(world: World, id: String, action: String) -> #(Int, String) {
  board.post(world, root <> "/" <> id <> "/actions", support.fresh("act"), [
    #("action", json.string(action)),
    #("revision", json.int(1)),
  ])
}

fn card(world: World, id: String) -> tasks.Task {
  let assert Ok(task) =
    tasks.get(world.context.tasks, "person/" <> people.local_user.id, id)
  task
}

/// Every loop that could start the card again has looked at it.
fn passes(world: World) -> Nil {
  use _ <- list.each([1, 2])
  goal.pass(world)
  settle.pass(world.context)
}

/// Where a stopped run without a check stands too.
fn stays_stopped(world: World, id: String) -> Nil {
  passes(world)
  let task = card(world, id)
  assert #(task.status, task.claim_no) == #(tasks.Blocked, 1)
  let assert Some(block) = task.block
  assert block.code == Some("run_stopped")
  // Only the person starts it again.
  let assert #(200, _) = act(world, id, "unblock")
  passes(world)
  let again = card(world, id)
  assert #(again.status, again.claim_no) == #(tasks.Running, 2)
}

fn stopped_by(world: World, id: String, verdict: String) -> World {
  let provider =
    models.provider(fn(_) {
      assert act(world, id, "stop").0 == 200
      let output =
        json.object([
          #("content", json.string(verdict)),
          #("tool_calls", json.preprocessed_array([])),
        ])
      Ok(models.Answer(
        model: support.model,
        output: json.to_string(output),
        input_tokens: 100,
        output_tokens: 10,
        cached_input_tokens: 0,
        cache_write_tokens: 0,
      ))
    })
  board.World(
    ..world,
    context: Context(..world.context, provider: Some(provider)),
  )
}

pub fn a_stop_while_the_judge_reads_is_final_test() -> Nil {
  use world <- board.with_world
  use verdict <- list.each([goal.met(), goal.not_met("no sources")])
  let #(id, criterion) = created(world, [])
  let #(turn, _) = goal.take(world, criterion)
  goal.finish(world, turn, "Draft", [])
  goal.pass(stopped_by(world, id, verdict))
  stays_stopped(world, id)
}

pub fn a_stop_before_the_check_begins_is_final_test() -> Nil {
  use world <- board.with_world
  let sends = process.new_subject()
  let world = goal.judged_by(world, [], sends)
  let #(id, criterion) = created(world, [])
  let #(turn, _) = goal.take(world, criterion)
  goal.finish(world, turn, "Draft", [])
  let assert #(200, _) = act(world, id, "stop")
  stays_stopped(world, id)
  assert support.count(sends) == 0
}

pub fn a_stop_during_a_repeat_is_final_test() -> Nil {
  use world <- board.with_world
  let #(id, criterion) = created(world, [goal.command()])
  let #(first, _) = goal.take(world, criterion)
  goal.finish(world, first, "Draft", goal.exited(1, "red"))
  goal.pass(world)
  let #(second, message) = goal.take(world, criterion)
  assert string.contains(message, "red")
  let assert #(200, _) = act(world, id, "stop")
  let assert #(200, _) =
    support.call(world.context, second, second.token, "stopped", "s", [])
  stays_stopped(world, id)
}

/// The request and the action still find the turn working, the stop itself finds
/// it done.
pub fn a_stop_that_meets_the_end_of_the_work_is_final_test() -> Nil {
  use world <- board.with_world
  let sends = process.new_subject()
  let world = goal.judged_by(world, [], sends)
  let #(id, criterion) = goal.started(world, [])
  let #(turn, _) = goal.take(world, criterion)
  let calls = process.new_subject()
  list.each([1, 2, 3], process.send(calls, _))
  let find_team = fn(person, team, name) {
    case process.receive(calls, within: 0) {
      Ok(3) -> goal.finish(world, turn, "Draft", [])
      _ -> Nil
    }
    world.context.conversations.find_team(person, team, name)
  }
  let conversations =
    context.Conversations(..world.context.conversations, find_team:)
  let racing =
    board.World(..world, context: Context(..world.context, conversations:))
  let assert #(200, stopped) = board.act(racing, id, "stop", board.at(1))
  assert process.receive(calls, within: 0) == Error(Nil)
  assert board.text(stopped, ["task", "status"]) == "ready"
  passes(world)
  assert board.status(world, id) == "ready"
  assert support.count(sends) == 0
}

/// The first turn ends during Stop. The same claim starts its next cycle
/// before Stop can settle the first turn.
pub fn a_team_stop_conflicts_when_the_next_cycle_is_running_test() -> Nil {
  use world <- board.with_world
  let #(id, criterion) = goal.started(world, [goal.command()])
  let #(first, _) = goal.take(world, criterion)
  let calls = process.new_subject()
  list.each([1, 2, 3, 4], process.send(calls, _))
  let find_team = fn(person, team, name) {
    case process.receive(calls, within: 0) {
      Ok(3) -> goal.finish(world, first, "Draft", goal.exited(1, "red"))
      Ok(4) -> goal.pass(world)
      _ -> Nil
    }
    world.context.conversations.find_team(person, team, name)
  }
  let conversations =
    context.Conversations(..world.context.conversations, find_team:)
  let racing =
    board.World(..world, context: Context(..world.context, conversations:))
  let #(status, body) = board.act(racing, id, "stop", board.at(1))
  assert process.receive(calls, within: 0) == Error(Nil)
  assert board.status(world, id) == "running"
  let #(second, message) = goal.take(world, criterion)
  assert second.id != first.id
  assert string.contains(message, "red")
  assert status == 409
  assert board.text(body, ["error"]) == "not_allowed"
}

//// Who ends a task of the agent at each level of autonomy.

import audit
import gleam/json
import gleam/list
import gleam/string
import hub/action_log_support as log
import hub/autonomy.{type Autonomy, Full, Read, Reversible}
import hub/context.{Context}
import hub/support
import hub/team_board_support.{type World, World} as board

fn at(world: World, level: Autonomy) -> World {
  World(..world, context: Context(..world.context, autonomy: level))
}

/// The agent does the task and says that it is done.
fn done(world: World, id: String, title: String) -> Nil {
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  let #(turn, _) = board.engine_takes(world, title)
  board.complete(world, turn, "The answer")
}

pub fn with_full_autonomy_a_task_ends_with_its_turn_test() -> Nil {
  use world <- board.with_world
  let world = at(world, Full)
  let title = support.fresh("Alone")
  let id = board.added(world, title, "agent")
  let next = board.added(world, support.fresh("Next"), "agent")
  let waits = [#("waits_for", json.array([id], json.string))]
  let assert #(200, _) = board.act(world, next, "link", waits)
  assert board.status(world, next) == "todo"
  let before = log.mark(world.database)
  done(world, id, title)
  let shown = board.read(world, id)
  assert board.text(shown, ["task", "status"]) == "done"
  assert string.contains(shown, "\"result\":\"The answer\"")
  // What waited for it may start.
  assert board.status(world, next) == "ready"
  assert list.any(
    log.who(log.targeting(log.after(world.database, before), "task/" <> id)),
    fn(entry) { entry.1 == audit.Engine },
  )
}

pub fn a_task_handed_to_the_agent_later_ends_too_test() -> Nil {
  use world <- board.with_world
  let world = at(world, Full)
  let title = support.fresh("Handed over")
  let id = board.added(world, title, world.bo.id)
  assert string.contains(board.read(world, id), "\"review_required\":false")
  let assert #(200, _) = board.assign(world, id, "agent", 0)
  done(world, id, title)
  assert board.status(world, id) == "done"
}

pub fn at_a_lower_level_a_person_accepts_test() -> Nil {
  use level <- list.each([Reversible, Read])
  use world <- board.with_world
  let world = at(world, level)
  let title = support.fresh("Looked at")
  let id = board.added(world, title, "agent")
  done(world, id, title)
  assert board.status(world, id) == "review"
}

/// A higher level takes no task away from the person who was to accept it.
pub fn a_task_keeps_the_rule_it_was_given_with_test() -> Nil {
  use world <- board.with_world
  let title = support.fresh("Before")
  let id = board.added(at(world, Read), title, "agent")
  let world = at(world, Full)
  let assert #(200, listed) = board.get(world, board.board_path(world.team))
  assert string.contains(listed, "\"review_required\":true")
  assert string.contains(board.read(world, id), "\"review_required\":true")
  done(world, id, title)
  assert board.status(world, id) == "review"
  let assert #(200, _) = board.act(world, id, "accept", board.at(1))
  assert board.status(world, id) == "done"
}

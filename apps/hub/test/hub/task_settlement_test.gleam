//// A submitted answer belongs to the finish, including after lease recovery.

import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import hub/context.{type Context, Context}
import hub/support
import hub/team_board/settle
import hub/team_board_support.{type World} as board
import people
import storage
import task_assignments
import task_comments
import tasks

fn completed(world: World) -> #(String, String) {
  let title = support.fresh("settle")
  let id = board.added(world, title, "agent")
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  let #(turn, _) = board.engine_takes(world, title)
  board.complete(world, turn, "{\"text\":\"For review\"}")
  #(id, turn.id)
}

fn card(world: World, id: String) -> tasks.Task {
  let assert Ok(task) =
    tasks.get(world.context.tasks, "team/" <> world.team, id)
  task
}

fn broken(world: World) -> Context {
  Context(..world.context, board_store: fn(actor) {
    tasks.postgres_telling(world.database, actor:, tell: fn(_, _, _, _, _) {
      Error(storage.Unavailable)
    })
  })
}

fn unfinished(world: World, id: String) -> Nil {
  let board_id = "team/" <> world.team
  assert card(world, id).status == tasks.Running
  let assert Ok(attempts) =
    task_assignments.attempts(world.context.tasks, board_id, id)
  use attempt <- list.each(attempts)
  assert attempt.result == None
}

fn submitted_once(world: World, id: String, turn: String) -> Nil {
  let task = card(world, id)
  settle.task(world.context, world.team, task)
  settle.task(world.context, world.team, task)
  assert card(world, id).status == tasks.Review
  let assert Ok([post]) =
    task_comments.list(world.database, "team/" <> world.team, id)
  assert post.id == "result-" <> turn
  assert post.turn_id == Some(turn)
  assert post.kind == "agent"
  assert post.text == "For review"
}

pub fn a_failed_finish_leaves_no_final_post_test() -> Nil {
  use world <- board.with_world
  let #(id, turn) = completed(world)
  settle.task(broken(world), world.team, card(world, id))
  unfinished(world, id)
  assert task_comments.list(world.database, "team/" <> world.team, id) == Ok([])
  submitted_once(world, id, turn)
}

fn expire(world: World, id: String) -> Nil {
  let assert Ok(_) =
    tasks.heartbeat(world.context.tasks, "team/" <> world.team, id, 1, 1)
  process.sleep(1100)
}

pub fn retrying_a_recovered_claim_publishes_the_original_turn_once_test() -> Nil {
  use world <- board.with_world
  let #(id, turn) = completed(world)
  expire(world, id)
  settle.task(broken(world), world.team, card(world, id))
  assert card(world, id).claim_no == 2
  unfinished(world, id)
  assert task_comments.list(world.database, "team/" <> world.team, id) == Ok([])
  submitted_once(world, id, turn)
}

pub fn an_unrelated_claim_cannot_adopt_a_finished_turn_test() -> Nil {
  use world <- board.with_world
  let #(id, turn) = completed(world)
  let board_id = "team/" <> world.team
  expire(world, id)
  // Even the same worker name is not proof that this was a recovery.
  let assert Ok(_) =
    tasks.claim(
      world.context.tasks,
      board_id,
      id,
      "agent/" <> people.local_user.id <> "/1",
      support.fresh("other"),
      60,
      Some("agent"),
    )
  assert task_comments.post(
      world.database,
      board_id,
      id,
      1,
      turn,
      "stale",
      "agent",
      "agent",
      "Stale",
      None,
    )
    == Error(tasks.StaleClaim)
  settle.task(world.context, world.team, card(world, id))
  unfinished(world, id)
  assert task_comments.list(world.database, board_id, id) == Ok([])
}

import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/context.{Context}
import hub/goal_support as goal
import hub/support
import hub/team_board_support.{World} as board
import models
import sessions
import usage

pub fn a_shared_block_does_not_name_the_payers_limit_test() -> Nil {
  use world <- board.with_world
  use code <- list.each([
    "person_limit_reached",
    "team_limit_reached",
    "key_limit_reached",
    "budget_exhausted",
  ])
  let title = support.fresh("Limited")
  let id = board.added(world, title, "agent")
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  let #(turn, _) = board.engine_takes(world, title)
  let assert Ok(_) =
    sessions.fail_turn(
      world.context.turns,
      turn_id: turn.id,
      claim_number: 1,
      code:,
    )
  let blocked = board.read(world, id)
  assert board.text(blocked, ["task", "block", "note"]) == "limit_reached"
  assert !string.contains(blocked, code)
}

pub fn a_judge_without_money_keeps_the_scope_off_the_board_test() -> Nil {
  use world <- board.with_world
  let provider = models.provider(fn(_) { panic as "over-limit dispatch" })
  let context = Context(..world.context, provider: Some(provider))
  let world = World(..world, context:)
  let assert Ok(Nil) =
    usage.set_limit(
      usage.postgres(world.database),
      account: "team/" <> world.team,
      period: "day",
      limit_micro: Some(0),
    )
  let #(id, criterion) = goal.started(world, [])
  let #(turn, _) = goal.take(world, criterion)
  goal.finish(world, turn, "Done", [])
  goal.pass(world)
  let shown = board.read(world, id)
  let assert Ok(Nil) =
    usage.set_limit(
      usage.postgres(world.database),
      account: "team/" <> world.team,
      period: "day",
      limit_micro: None,
    )
  assert string.contains(shown, "limit_looks_again_at")
  assert !string.contains(shown, "team_limit_reached")
  // Another test would judge it now.
  let assert #(200, _) = board.act(world, id, "cancel", [])
  Nil
}

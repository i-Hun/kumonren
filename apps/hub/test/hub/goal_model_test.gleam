import gleam/erlang/process
import gleam/json
import gleam/option.{None, Some}
import gleam/string
import hub/config
import hub/context.{Context}
import hub/goal_support as goal
import hub/model_choice_test
import hub/model_setting
import hub/support
import hub/team_board_support.{type World, World} as board
import models
import storage
import task_models
import usage

pub fn routed(
  world: World,
  kind: String,
  sends: process.Subject(String),
) -> World {
  let scope = "team/" <> world.team
  let assert Ok(_) =
    task_models.configure_purpose(
      world.database,
      scope,
      kind,
      Some("studio"),
      "route",
    )
  let settings = model_choice_test.settings()
  let assert [studio] = settings.additional_models
  let provider =
    models.provider(fn(request) {
      process.send(sends, request.request_id)
      let output =
        json.object([
          #("content", json.string(goal.met())),
          #("tool_calls", json.preprocessed_array([])),
        ])
        |> json.to_string
      Ok(models.Answer(request.route, output, 100, 10, 0, 0))
    })
  let primary = support.provider(sends, support.model, fn() { Nil })
  let settings =
    config.Config(..settings, additional_models: [
      model_setting.Model(..studio, provider:),
    ])
  let ctx = context.build(world.database, settings, Some(primary))
  World(..world, context: support.with_sandboxes(ctx))
}

pub fn clear(world: World, kind: String) -> Nil {
  let assert Ok(_) =
    task_models.configure_purpose(
      world.database,
      "team/" <> world.team,
      kind,
      None,
      "clear",
    )
  Nil
}

pub fn a_judge_with_an_unread_cost_replays_the_same_route_after_a_setting_change_test() -> Nil {
  use world <- board.with_world
  let sends = process.new_subject()
  let world = routed(world, "judge", sends)
  let #(id, criterion) = goal.started(world, [])
  let #(turn, _) = goal.take(world, criterion)
  goal.finish(world, turn, "Draft", [])
  let interrupted =
    Context(..world.context, turn_costs: fn(_) { Error(storage.Unavailable) })
  goal.pass(World(..world, context: interrupted))
  assert process.receive(sends, 0) == Ok("goal/" <> turn.id)
  let judge = "judge-" <> turn.id
  assert usage.turn_costs(world.database, [judge])
    == Ok([#(judge, usage.TurnCost(340, 0))])
  clear(world, "judge")
  goal.pass(world)
  assert goal.verdicts(world, id) == ["passed"]
  assert support.count(sends) == 0
}

pub fn a_removed_judge_never_falls_back_to_the_operator_test() -> Nil {
  use world <- board.with_world
  let sends = process.new_subject()
  let world = routed(world, "judge", sends)
  let #(id, criterion) = goal.started(world, [])
  let #(turn, _) = goal.take(world, criterion)
  goal.finish(world, turn, "Draft", [])
  goal.pass(
    World(..world, context: Context(..world.context, additional_models: [])),
  )
  assert support.count(sends) == 0
  assert string.contains(goal.reason(world, id), "model_unavailable")
}

pub fn judge_cannot_send_after_starter_loses_access_test() -> Nil {
  use world <- board.with_world
  let sends = process.new_subject()
  let world = goal.judged_by(world, [goal.met()], sends)
  let #(id, criterion) = goal.started(world, [])
  let #(turn, _) = goal.take(world, criterion)
  goal.finish(world, turn, "Draft", [])
  let inactive = Context(..world.context, is_active: fn(_) { Ok(False) })
  goal.pass(World(..world, context: inactive))
  assert support.count(sends) == 0
  assert board.status(world, id) == "blocked"
}

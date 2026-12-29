//// Backups of the purposes that are not the chat of a person.

import gleam/erlang/process.{type Subject}
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import hub/agent_support
import hub/config
import hub/context.{type Context}
import hub/delegation_support as split
import hub/goal_support as goal
import hub/model_chain_support
import hub/model_choice_test
import hub/model_setting
import hub/support
import hub/team_board_support.{type World, World} as board
import models
import pog
import task_models

/// The operator model answers; "studio" refuses with a spent quota.
fn routes(world: World, sent: Subject(String)) -> World {
  let answer = fn(name) {
    let output =
      json.object([
        #("content", json.string(goal.met())),
        #("tool_calls", json.preprocessed_array([])),
      ])
      |> json.to_string
    process.send(sent, name)
    Ok(models.Answer(name, output, 100, 10, 0, 0))
  }
  let limited =
    models.provider(fn(_) {
      process.send(sent, "studio")
      Error(models.Interrupted(models.Refused(429, models.AskedMs(1000))))
    })
  let settings = model_choice_test.settings()
  let assert [studio] = settings.additional_models
  // The cooldown of one test must not reach the next.
  let assert Ok(_) =
    pog.query("delete from models.cooldown where quota = 'route:studio'")
    |> pog.execute(world.database)
  let studio =
    model_setting.Model(..studio, provider: limited, turn_request_limit: 12)
  let settings = config.Config(..settings, additional_models: [studio])
  let primary = models.provider(fn(_) { answer(support.model) })
  let context =
    context.build(world.database, settings, Some(primary))
    |> support.with_sandboxes
  World(..world, context:)
}

fn backed(world: World, scope: String, purpose: String) -> Nil {
  let assert Ok(_) =
    task_models.configure_purpose(
      world.database,
      scope,
      purpose,
      Some("studio"),
      support.fresh("choose"),
    )
  let assert Ok(_) =
    task_models.configure_backups(
      world.database,
      scope,
      purpose,
      [support.model],
      support.fresh("backups"),
    )
  Nil
}

/// The sends so far, each model once per run of repeats.
fn sent_to(sent: Subject(String)) -> List(String) {
  model_chain_support.drain(sent, [])
  |> list.reverse
  |> list.chunk(fn(name) { name })
  |> list.filter_map(list.first)
}

fn ask_model(context: Context, turn: support.Turn) -> #(Int, String) {
  support.call(
    context,
    turn,
    turn.token,
    "model-calls",
    "model-1",
    support.model_body("studio"),
  )
}

fn executor_falls_back(named: Bool) -> Nil {
  use world <- board.with_world
  let sent = process.new_subject()
  let world = routes(world, sent)
  let team = "team/" <> world.team
  let lead = split.lead(world)
  // A specialist with no setting of its own takes the subagent chain.
  backed(world, team, "subagent")
  let role = case named {
    False -> ""
    True -> {
      let name = support.fresh("expert")
      agent_support.publish(world.database, team, name, 1, "", "Calculate.")
      team <> "/" <> name
    }
  }
  let part = split.part(support.fresh("Backed"), role)
  split.splits(world.context, lead.turn, [part])
  let #(worker, _) = split.take(world.context, part.title)
  assert ask_model(world.context, worker).0 == 200
  assert sent_to(sent) == ["studio", support.model]
}

pub fn a_subagent_moves_to_its_backup_test() -> Nil {
  executor_falls_back(False)
}

pub fn a_specialist_inherits_the_subagent_backups_test() -> Nil {
  executor_falls_back(True)
}

pub fn a_judge_moves_to_its_backup_test() -> Nil {
  use world <- board.with_world
  let sent = process.new_subject()
  let world = routes(world, sent)
  backed(world, "team/" <> world.team, "judge")
  let #(id, criterion) = goal.started(world, [])
  let #(turn, _) = goal.take(world, criterion)
  goal.finish(world, turn, "Draft", [])
  goal.pass(world)
  assert goal.verdicts(world, id) == ["passed"]
  assert sent_to(sent) == ["studio", support.model]
}

pub fn a_consultation_moves_to_the_specialist_backup_test() -> Nil {
  use world <- board.with_world
  let sent = process.new_subject()
  let single = world.context
  let world = routes(world, sent)
  let context = world.context
  let name = support.fresh("helper")
  let team = "team/" <> world.team
  agent_support.publish(
    world.database,
    team,
    name,
    1,
    "tools: [send]\n",
    "Check arithmetic.",
  )
  let session = support.fresh("consult")
  let turn = support.claimed(single, session)
  backed(world, "person/local", "specialist")
  let arguments =
    json.object([
      #("agent", json.string(team <> "/" <> name)),
      #("question", json.string("What?")),
    ])
    |> json.to_string
  let #(status, _) =
    support.call(context, turn, turn.token, "send", support.fresh("send"), [
      #("call_id", json.string("call-1")),
      #("tool", json.string("ask_agent")),
      #("arguments", json.string(arguments)),
    ])
  let assert Ok(_) =
    task_models.configure_purpose(
      world.database,
      "person/local",
      "specialist",
      None,
      support.fresh("clear"),
    )
  let assert Ok(_) =
    task_models.configure_backups(
      world.database,
      "person/local",
      "specialist",
      [],
      support.fresh("clear"),
    )
  split.finish(context, turn, "Done")
  assert status == 200
  assert sent_to(sent) == ["studio", support.model]
}

//// The board's choice follows the actual work, not later conversation settings.

import delegation
import gleam/erlang/process
import gleam/http
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/string
import hub/context.{Context}
import hub/delegation_support as split
import hub/goal_support as goal
import hub/model_setting
import hub/model_setting_test
import hub/openapi_broken as broken
import hub/split_parts
import hub/split_task_test
import hub/support
import hub/team_board_support.{type World, World} as board
import models
import people
import sessions
import task_models
import wisp/simulate

pub fn both(
  world: World,
  primary: models.Provider,
  second: models.Provider,
) -> World {
  let assert Ok(config) =
    model_setting_test.fast([#("KUMONREN_MODEL_SPARE", "local")])
  let assert [other] = config.additional_models
  let assert Ok(retry) = models.retry_policy(3, 1, 1000, 620_000)
  let context =
    Context(
      ..context.build(world.database, config, Some(primary)),
      additional_models: [model_setting.Model(..other, provider: second)],
      retry:,
    )
  World(..world, context: support.with_sandboxes(context))
}

fn create(world: World, title: String, model: String) -> String {
  let assert #(200, body) =
    board.post(world, board.board_path(world.team), support.fresh("k"), [
      #("title", json.string(title)),
      #("assignee", json.string("agent")),
      #("model", json.string(model)),
    ])
  board.text(body, ["task", "id"])
}

fn ask(world: World, turn: support.Turn, model: String) -> #(Int, String) {
  support.call(
    world.context,
    turn,
    turn.token,
    "model-calls",
    "model-1",
    support.model_body(model),
  )
}

pub fn a_deferred_start_and_its_replay_use_the_card_route_test() -> Nil {
  use world <- board.with_world
  let sends = process.new_subject()
  let local = support.provider(sends, "local", fn() { Nil })
  let world = both(world, local, local)
  let title = support.fresh("Scheduled")
  let id = create(world, title, "local")
  let assert #(200, _) =
    board.act(world, id, "schedule", [#("start_at", json.int(1)), ..board.at(0)])
  goal.pass(world)
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  let #(turn, _) = goal.take(world, title)
  let assert #(200, claim) = support.claim(world.context, turn.claim_key)
  assert support.text_of(claim, "model") == "local"
  assert ask(world, turn, support.model).0 == 403
  let assert #(200, response) = ask(world, turn, "local")
  assert ask(world, turn, "local") == #(200, response)
  assert support.count(sends) == 1
}

pub fn a_retry_of_an_interrupted_start_keeps_the_first_choice_test() -> Nil {
  use world <- board.with_world
  let local = support.provider(process.new_subject(), "local", fn() { Nil })
  let world = both(world, local, local)
  let scope = "team/" <> world.team
  let assert Ok(_) =
    task_models.configure(world.database, scope, Some("local"), "choose")
  let title = support.fresh("Interrupted")
  let id = board.added(world, title, "agent")
  let away =
    World(
      ..world,
      context: broken.accept_fails(world.context, sessions.TryAgain),
    )
  let assert #(503, _) = board.act(away, id, "start", board.at(0))
  let assert Ok(_) =
    task_models.configure(world.database, scope, Some(support.model), "change")
  let assert #(200, again) = board.act(world, id, "start", board.at(0))
  assert string.contains(again, "\"replayed\":true")
  let #(turn, _) = goal.take(world, title)
  assert ask(world, turn, "local").0 == 200
}

pub fn a_card_never_buys_a_spare_after_a_temporary_refusal_test() -> Nil {
  use world <- board.with_world
  let sends = process.new_subject()
  let primary =
    models.provider(fn(_) {
      Error(models.Interrupted(models.Refused(429, models.NotAsked)))
    })
  let spare = support.provider(sends, "local", fn() { Nil })
  let world = both(world, primary, spare)
  let title = support.fresh("Primary")
  let id = create(world, title, support.model)
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  let #(turn, _) = goal.take(world, title)
  // The card sleeps and asks the same model again later.
  assert ask(world, turn, support.model)
    == #(409, "{\"error\":\"models_cooling\"}")
  assert support.count(sends) == 0
}

/// A provider that times out on the first `failures` sends and then answers.
fn timing_out(failures: Int) -> models.Provider {
  let sends = process.new_subject()
  list.repeat(Nil, failures)
  |> list.each(process.send(sends, _))
  models.provider(fn(_) {
    case process.receive(sends, within: 0) {
      Ok(Nil) -> Error(models.Interrupted(models.Lost("timeout")))
      Error(Nil) ->
        Ok(models.Answer(
          model: support.model,
          output: "synthetic output",
          input_tokens: 100,
          output_tokens: 10,
          cached_input_tokens: 0,
          cache_write_tokens: 0,
        ))
    }
  })
}

/// Runs one turn of a card as the engine does: a model request without an
/// answer ends the turn as failed.
fn worked(world: World, provider: models.Provider) -> #(String, String) {
  let world = both(world, provider, provider)
  let title = support.fresh("Slow provider")
  let id = create(world, title, support.model)
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  let #(turn, _) = goal.take(world, title)
  let #(status, _) = ask(world, turn, support.model)
  case status {
    200 -> goal.finish(world, turn, "Done", [])
    _ -> {
      let assert #(200, _) =
        support.call(world.context, turn, turn.token, "fail", "fail", [
          #("code", json.string("model_no_answer")),
        ])
      Nil
    }
  }
  goal.pass(world)
  #(id, board.read(world, id))
}

pub fn one_provider_timeout_does_not_block_the_card_test() -> Nil {
  use world <- board.with_world
  let #(id, _) = worked(world, timing_out(1))
  assert board.status(world, id) != "blocked"
}

pub fn exhausted_repeats_block_the_card_as_temporary_test() -> Nil {
  use world <- board.with_world
  let #(id, detail) = worked(world, timing_out(3))
  assert board.status(world, id) == "blocked"
  assert board.text(detail, ["task", "block", "code"]) == "model_no_answer"
  assert board.text(detail, ["task", "block", "reason"]) == "transient"
  let note = board.text(detail, ["task", "block", "note"])
  assert !string.contains(note, "no longer available")
  // No new attempt: it would run the completed tool calls again.
  assert board.revision(world, id) == 1
}

pub fn a_removed_model_prevents_manual_and_deferred_claims_test() -> Nil {
  use world <- board.with_world
  let local = support.provider(process.new_subject(), "local", fn() { Nil })
  let id = create(both(world, local, local), support.fresh("Retired"), "local")
  assert board.act(world, id, "start", board.at(0))
    == #(409, "{\"error\":\"model_unavailable\"}")
  let assert #(200, _) =
    board.act(world, id, "schedule", [#("start_at", json.int(1)), ..board.at(0)])
  goal.pass(world)
  let detail = board.read(world, id)
  assert string.contains(board.text(detail, ["plan", "start_note"]), "model")
  assert board.status(world, id) == "ready"
  assert board.revision(world, id) == 0
}

pub fn a_new_attempt_can_use_another_model_test() -> Nil {
  use world <- board.with_world
  let sends = process.new_subject()
  let primary = support.provider(sends, support.model, fn() { Nil })
  let second = support.provider(sends, "local", fn() { Nil })
  let world = both(world, primary, second)
  let title = support.fresh("Again")
  let id = create(world, title, support.model)
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  let #(first, _) = goal.take(world, title)
  assert ask(world, first, support.model).0 == 200
  goal.finish(world, first, "Draft", [])
  let assert #(200, _) = board.act(world, id, "send_back", board.at(1))
  let edit = board.board_path(world.team) <> "/" <> id <> "/model"
  let assert #(200, _) =
    board.post(world, edit, "next", [
      #("model", json.string("local")),
      ..board.at(1)
    ])
  let assert #(200, _) = board.act(world, id, "start", board.at(1))
  let #(next, _) = goal.take(world, title)
  assert ask(world, next, "local").0 == 200
  goal.finish(world, next, "Fixed", [])
  assert board.status(world, id) == "review"
  assert support.count(sends) == 2
}

pub fn split_cards_inherit_the_leads_chat_without_a_board_setting_test() -> Nil {
  use world <- board.without_model
  let local = support.provider(process.new_subject(), "local", fn() { Nil })
  let world = both(world, local, local)
  let name = support.fresh("planner")
  let path = "/api/v1/teams/" <> world.team <> "/sessions/" <> name
  let assert #(202, _) =
    board.post(world, path <> "/messages", "plan", [
      #("text", json.string(name)),
      #("model", json.string("local")),
    ])
  let #(lead, _) = split.take(world.context, name)
  let assert [first, second] as parts = split.two()
  split.splits(world.context, lead, parts)
  let #(a, claim) = split.take(world.context, first.title)
  assert support.text_of(claim, "model") == "local"
  let card = board.read(world, delegation.task_id(lead.id, "split", 0))
  assert board.text(card, ["task", "model_source"]) == "chat"
  split.finish(world.context, a, "One")
  let #(b, _) = split.take(world.context, second.title)
  split.finish(world.context, b, "Two")
  split_parts.pass(world.context)
  let #(resumed, _) = split.take(world.context, name)
  let assert #(200, _) = split.split(world.context, resumed, parts)
  split.finish(world.context, resumed, "Complete")
}

pub fn a_background_pass_uses_the_lead_model_before_any_part_exists_test() -> Nil {
  use world <- board.without_model
  let local = support.provider(process.new_subject(), "local", fn() { Nil })
  let world = both(world, local, local)
  let title = support.fresh("Planner")
  let task = create(world, title, "local")
  let assert #(200, _) = board.act(world, task, "start", board.at(0))
  let #(turn, claim) = split.take(world.context, title)
  let lead = split.Lead(task, title, turn, claim)
  let part = split.part(support.fresh("Restart"), "")
  split_task_test.store(world, lead, [part], 3600, True, "recover")
  assert split_parts.refresh(world.context, turn.id) == Ok(Nil)
  let id = delegation.task_id(turn.id, "recover", 0)
  let card = board.read(world, id)
  assert board.text(card, ["task", "model_source"]) == "chat"
  let #(worker, claim) = split.take(world.context, part.title)
  assert support.text_of(claim, "model") == "local"
  split.finish(world.context, worker, "Recovered")
  board.set_default(world)
  split_task_test.store(world, lead, [part], 3600, True, "configured")
  assert split_parts.refresh(world.context, turn.id) == Ok(Nil)
  let id = delegation.task_id(turn.id, "configured", 0)
  let card = board.read(world, id)
  assert board.text(card, ["task", "model_source"]) == "setting"
  let #(worker, claim) = split.take(world.context, part.title)
  assert support.text_of(claim, "model") == world.context.model
  split.finish(world.context, worker, "Configured")
}

pub fn a_missing_choice_only_stops_agent_work_test() -> Nil {
  use world <- board.without_model
  let manual = board.added(world, "For me", people.local_user.id)
  let assert #(200, _) = board.act(world, manual, "start", board.at(0))
  assert board.status(world, manual) == "running"
  let id = board.added(world, "For the agent", "agent")
  assert board.act(world, id, "start", board.at(0))
    == #(409, "{\"error\":\"model_not_selected\"}")
  assert board.revision(world, id) == 0
}

pub fn a_model_removed_after_start_blocks_the_pending_turn_test() -> Nil {
  use original <- board.with_world
  let local = support.provider(process.new_subject(), "local", fn() { Nil })
  let world = both(original, local, local)
  let id = create(world, support.fresh("Pending"), "local")
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  let assert #(204, _) = support.claim(original.context, support.fresh("check"))
  let detail = board.read(world, id)
  assert board.text(detail, ["task", "status"]) == "blocked"
  let note = board.text(detail, ["task", "block", "note"])
  assert string.contains(note, "no longer available")
}

pub fn an_unavailable_goal_executor_blocks_instead_of_switching_test() -> Nil {
  use original <- board.with_world
  let local = support.provider(process.new_subject(), "local", fn() { Nil })
  let world = both(original, local, local)
  let scope = "team/" <> world.team
  let assert Ok(_) =
    task_models.configure(world.database, scope, Some("local"), "choose")
  let #(id, marker) = goal.started(world, [goal.command()])
  let #(turn, _) = goal.take(world, marker)
  goal.finish(world, turn, "Draft", goal.exited(1, "red"))
  let assert Ok(_) =
    task_models.configure(world.database, scope, Some(support.model), "change")
  goal.pass(original)
  assert board.status(world, id) == "blocked"
  assert string.contains(goal.reason(world, id), "model")
  assert goal.messages(world, id) == 1
}

fn change_chat(world: World, id: String) -> String {
  let name = board.text(board.read(world, id), ["run", "conversation"])
  let path = "/api/v1/teams/" <> world.team <> "/sessions/" <> name
  let assert #(200, _) =
    simulate.request(http.Put, path <> "/settings")
    |> simulate.header("authorization", "Bearer " <> support.access_token)
    |> simulate.json_body(json.object([#("model", json.string("local"))]))
    |> support.send(world.context, _)
  name
}

pub fn a_racing_chat_turn_cannot_absorb_work_for_another_model_test() -> Nil {
  use world <- board.with_world
  let primary =
    support.provider(process.new_subject(), support.model, fn() { Nil })
  let world = both(world, primary, primary)
  let #(id, marker) = goal.started(world, [goal.command()])
  let #(turn, _) = goal.take(world, marker)
  goal.finish(world, turn, "Draft", goal.exited(1, "red"))
  let _name = change_chat(world, id)
  let private = support.fresh("Private")
  let race = fn(session, key, text, sandbox, choice) {
    case string.contains(text, marker) {
      True -> {
        let assert Ok(_) =
          world.context.accept_message(session, "chat", private, sandbox)
        Nil
      }
      False -> Nil
    }
    world.context.accept_with_choice(session, key, text, sandbox, choice)
  }
  goal.pass(
    World(..world, context: Context(..world.context, accept_with_choice: race)),
  )
  let #(chat, _) = goal.take(world, private)
  let assert #(200, reply) =
    support.call(world.context, chat, chat.token, "steering", "steering", [])
  assert !string.contains(reply, marker)
  goal.finish(world, chat, "Other answer", [])
  goal.pass(world)
  let #(next, _) = goal.take(world, marker)
  assert ask(world, next, support.model).0 == 200
  goal.finish(world, next, "Fixed", goal.exited(0, "green"))
  goal.pass(world)
  assert board.status(world, id) == "review"
}

pub fn a_cycle_ignores_a_new_chat_choice_without_overwriting_it_test() -> Nil {
  use world <- board.with_world
  let sends = process.new_subject()
  let primary = support.provider(sends, support.model, fn() { Nil })
  let world = both(world, primary, primary)
  let #(id, criterion) = goal.started(world, [goal.command()])
  let #(turn, _) = goal.take(world, criterion)
  goal.finish(world, turn, "Draft", goal.exited(1, "red"))
  let name = change_chat(world, id)
  goal.pass(world)
  let #(turn, _) = goal.take(world, criterion)
  let assert #(200, claim) = support.claim(world.context, turn.claim_key)
  assert support.text_of(claim, "model") == support.model
  // A retry of Start must not move the binding back to the first cycle.
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  assert ask(world, turn, support.model).0 == 200
  goal.finish(world, turn, "Fixed", goal.exited(0, "green"))
  goal.pass(world)
  assert board.status(world, id) == "review"
  let message = support.fresh("Other work")
  board.say(world, name, message)
  let #(turn, _) = goal.take(world, message)
  let assert #(200, claim) = support.claim(world.context, turn.claim_key)
  assert support.text_of(claim, "model") == "local"
}

//// A delegated request keeps its own price but spends the caller's budget.

import delegation
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/string
import hub/agent_support
import hub/config
import hub/context.{type Context, Context}
import hub/delegation_support as split
import hub/executor_board_test
import hub/key_support
import hub/model_choice_test
import hub/model_setting
import hub/openapi_broken as broken
import hub/question_support
import hub/send_support
import hub/support
import hub/team_board_support.{type World} as board
import models
import sessions
import task_models
import usage
import usage_requests

fn specialist(world: World) -> String {
  let name = support.fresh("expert")
  let team = "team/" <> world.team
  agent_support.publish(world.database, team, name, 1, "", "Calculate.")
  team <> "/" <> name
}

fn configure(world: World, scope: String, kind: String, model: String) -> Nil {
  let assert Ok(_) =
    task_models.configure_purpose(
      world.database,
      scope,
      kind,
      Some(model),
      support.fresh("choose"),
    )
  Nil
}

fn routes(world: World, sent: process.Subject(String)) -> Context {
  let provider = fn(name) {
    models.provider(fn(_) {
      process.send(sent, name)
      Ok(models.Answer(
        model: name,
        output: "{\"content\":\"Four\",\"tool_calls\":[],\"cut\":false}",
        input_tokens: 100,
        output_tokens: 10,
        cached_input_tokens: 0,
        cache_write_tokens: 0,
      ))
    })
  }
  let settings = model_choice_test.settings()
  let assert [studio] = settings.additional_models
  let studio =
    model_setting.Model(
      ..studio,
      provider: provider(studio.model),
      turn_request_limit: 12,
    )
  let config = config.Config(..settings, additional_models: [studio])
  context.build(world.database, config, Some(provider(support.model)))
  |> support.with_sandboxes
}

pub fn a_consultation_uses_the_callers_pinned_specialist_not_the_target_teams_test() -> Nil {
  use world <- board.with_world
  let sent = process.new_subject()
  let context = routes(world, sent)
  let person = "person/" <> world.bo.id
  configure(world, person, "specialist", "studio")
  configure(world, "team/" <> world.team, "specialist", support.model)
  let key = key_support.key(context, world.bo.id)
  let name = support.fresh("program")
  let assert #(202, _) =
    support.send(
      context,
      support.post(
        "/api/v1/sessions/" <> name <> "/messages",
        key.secret,
        name,
        [
          #("text", json.string(name)),
          #("model", json.string(support.model)),
        ],
      ),
    )
  let #(turn, _) = agent_support.claimed(context, name)
  let agent = specialist(world)
  let question =
    json.object([
      #("agent", json.string(agent)),
      #("question", json.string("What is two plus two?")),
    ])
  let ask = fn(context) {
    support.call(context, turn, turn.token, "send", support.fresh("send"), [
      #("call_id", json.string("question")),
      #("tool", json.string("ask_agent")),
      #("arguments", json.string(json.to_string(question))),
    ])
  }
  let first = ask(context)
  assert string.contains(first.1, "Four")
  assert process.receive(sent, 0) == Ok("studio")
  configure(world, person, "specialist", support.model)
  assert ask(context) == first
  assert !string.contains(
    ask(Context(..context, additional_models: [])).1,
    "Four",
  )
  assert process.receive(sent, 0) == Error(Nil)
  assert usage.turn_used(world.database, turn.id, "") == Ok(#(340, 1))
  let assert Ok([row]) = usage_requests.operations(world.database, person)
  assert row.request_id == delegation.consultation_id(turn.id, "question")
  assert row.purpose == "specialist"
  assert row.actual_model == Some("studio")
  assert row.cost_micro == Some(340)
  split.finish(context, turn, "Done")
}

fn ask_model(
  context: Context,
  turn: support.Turn,
  model: String,
) -> #(Int, String) {
  support.call(
    context,
    turn,
    turn.token,
    "model-calls",
    "model-1",
    support.model_body(model),
  )
}

pub fn only_a_named_published_executor_uses_the_specialist_model_test() -> Nil {
  use world <- board.with_world
  let sent = process.new_subject()
  let context = routes(world, sent)
  let team = "team/" <> world.team
  let lead = split.lead(board.World(..world, context:))
  configure(world, team, "subagent", "studio")
  configure(world, team, "specialist", support.model)
  let expert = specialist(world)
  let plain = split.part(support.fresh("Plain"), "")
  let part = delegation.Work(..plain, role: expert)
  let named = split.part(support.fresh("Named"), expert)
  split.splits(context, lead.turn, [part, named])
  configure(world, team, "subagent", support.model)
  configure(world, team, "specialist", "studio")
  let #(a, claim) = split.take(context, part.title)
  let #(b, other) = split.take(context, named.title)
  assert support.text_of(claim, "model") == "studio"
  assert support.text_of(other, "model") == support.model
  assert ask_model(context, a, support.model).0 == 403
  let assert #(200, answer) = ask_model(context, a, "studio")
  assert ask_model(context, a, "studio") == #(200, answer)
  assert ask_model(context, b, support.model).0 == 200
  assert process.receive(sent, 0) == Ok("studio")
  assert process.receive(sent, 0) == Ok(support.model)
  assert process.receive(sent, 0) == Error(Nil)
  assert usage.turn_used(world.database, lead.turn.id, "") == Ok(#(460, 2))
  assert usage.turn_used(world.database, a.id, "") == Ok(#(0, 0))
  let assert Ok(rows) = usage_requests.operations(world.database, team)
  let assert Ok(first) =
    list.find(rows, fn(row) { row.request_id == a.id <> "/model-1" })
  let assert Ok(second) =
    list.find(rows, fn(row) { row.request_id == b.id <> "/model-1" })
  assert first.purpose == "subagent"
  assert first.actual_model == Some("studio")
  assert first.cost_micro == Some(340)
  assert second.purpose == "specialist"
  assert second.actual_model == Some(support.model)
  assert second.cost_micro == Some(120)
}

fn background(
  world: World,
  part: delegation.Work,
) -> #(split.Lead, String, support.Turn) {
  let lead = split.lead(world)
  configure(world, "team/" <> world.team, "subagent", "studio")
  let arguments =
    split.arguments([part], 60)
    |> string.replace("\"parts\":", "\"background\":true,\"parts\":")
  let receipt =
    split.call(world.context, lead.turn, arguments) |> send_support.content
  let task = delegation.task_id(lead.turn.id, "split", 0)
  assert string.contains(receipt, task)
  let #(first, claim) = split.take(world.context, part.title)
  assert support.text_of(claim, "model") == "studio"
  #(lead, task, first)
}

pub fn resuming_a_specialist_preserves_the_subagent_pin_and_lead_charges_test() -> Nil {
  use world <- split.with_board
  let sent = process.new_subject()
  let context = routes(world, sent)
  let world = board.World(..world, context:)
  let team = "team/" <> world.team
  let part = split.part(support.fresh("Calculate"), specialist(world))
  let #(lead, task, first) = background(world, part)
  assert ask_model(context, first, "studio").0 == 200
  let assert #(200, _) = board.act(world, task, "stop", board.at(1))
  let assert Ok(_) = sessions.confirm_stop(context.turns, first.id, 1)
  assert board.status(world, task) == "ready"

  // Both the fallback and the newly configured specialist now point elsewhere.
  configure(world, team, "subagent", support.model)
  configure(world, team, "specialist", support.model)
  executor_board_test.resume(world, lead.turn, task, first.id)
  let #(next, claim) = split.take(context, part.title)
  assert next.id != first.id
  assert support.text_of(claim, "model") == "studio"
  executor_board_test.resume(world, lead.turn, task, first.id)
  assert split.part_states(world, lead, 0) == ["Stopped", "Running"]
  assert ask_model(context, next, support.model).0 == 403
  let assert #(200, _) as answer = ask_model(context, next, "studio")
  assert ask_model(context, next, "studio") == answer
  assert send_support.received(sent) == ["studio", "studio"]
  assert usage.turn_used(world.database, lead.turn.id, "") == Ok(#(680, 2))
  let assert Ok(rows) = usage_requests.operations(world.database, team)
  list.each([first, next], fn(turn) {
    assert usage.turn_used(world.database, turn.id, "") == Ok(#(0, 0))
    let assert Ok(row) =
      list.find(rows, fn(row) { row.request_id == turn.id <> "/model-1" })
    assert row.purpose == "specialist"
    assert row.source == "subagent"
    assert row.model == "studio"
    assert row.actual_model == Some("studio")
    assert row.cost_micro == Some(340)
  })
  split.finish(context, next, "Four")
}

pub fn a_resumed_executor_cannot_spend_on_a_revoked_route_test() -> Nil {
  use world <- split.with_board
  let sent = process.new_subject()
  let context = routes(world, sent)
  let world = board.World(..world, context:)
  let part = split.part(support.fresh("Paused"), "")
  let #(lead, task, first) = background(world, part)
  question_support.waits(context, first, question_support.arguments)
  let assert #(200, _) = board.act(world, task, "stop", board.at(1))
  assert split.part_states(world, lead, 0) == ["Stopped"]
  configure(world, "team/" <> world.team, "subagent", support.model)
  executor_board_test.resume(world, lead.turn, task, first.id)
  let #(next, claim) = split.take(context, part.title)
  assert next.id != first.id
  assert support.text_of(claim, "model") == "studio"
  let retired = Context(..context, additional_models: [])
  assert ask_model(retired, next, "studio")
    == #(409, "{\"error\":\"model_unavailable\"}")
  assert sessions.read_turn(world.database, next.id)
    == Ok(sessions.Failed("model_unavailable"))
  assert send_support.received(sent) == []
  assert usage.turn_used(world.database, lead.turn.id, "") == Ok(#(0, 0))
  assert usage_requests.operations(world.database, "team/" <> world.team)
    == Ok([])
}

pub fn recovery_before_the_first_card_keeps_the_admitted_route_test() -> Nil {
  use world <- board.with_world
  let sent = process.new_subject()
  let context = routes(world, sent)
  let team = "team/" <> world.team
  let lead = split.lead(board.World(..world, context:))
  configure(world, team, "subagent", "studio")
  let part = split.part(support.fresh("Held"), "")
  let first = broken.boards_away(context, split.split(_, lead.turn, [part]))
  assert first.0 == 503
  assert split.tasks_named(world, part.title) == 0
  configure(world, team, "subagent", support.model)
  split.splits(context, lead.turn, [part])
  let #(worker, _) = split.take(context, part.title)
  assert ask_model(context, worker, "studio").0 == 200
  assert process.receive(sent, 0) == Ok("studio")
  assert process.receive(sent, 0) == Error(Nil)
}

pub fn an_unavailable_route_requires_an_explicit_choice_on_the_part_test() -> Nil {
  use world <- board.with_world
  let sent = process.new_subject()
  let context = routes(world, sent)
  let team = "team/" <> world.team
  let lead = split.lead(board.World(..world, context:))
  configure(world, team, "subagent", "studio")
  let part = split.part(support.fresh("Retired"), "")
  let retired = Context(..context, additional_models: [])
  let first = split.split(retired, lead.turn, [part])
  assert string.contains(send_support.content(first), "no longer available")
  let id = delegation.task_id(lead.turn.id, "split", 0)
  assert board.revision(world, id) == 0
  let assert Ok(_) =
    task_models.choose(world.database, team, id, 0, Some(support.model), "edit")
  split.splits(context, lead.turn, [part])
  let #(worker, _) = split.take(context, part.title)
  assert ask_model(context, worker, support.model).0 == 200
  assert process.receive(sent, 0) == Ok(support.model)
  assert process.receive(sent, 0) == Error(Nil)
}

pub fn a_cheaper_executor_leaves_room_at_the_leads_price_and_limit_test() -> Nil {
  use world <- board.with_world
  let sent = process.new_subject()
  let context = routes(world, sent)
  let team = "team/" <> world.team
  let assert Ok(_) =
    task_models.configure(world.database, team, Some("studio"), "choose")
  let assert [studio] = context.additional_models
  let context =
    Context(..context, additional_models: [
      model_setting.Model(..studio, turn_limit_micro: 35_000),
    ])
  let lead = split.lead(board.World(..world, context:))
  configure(world, team, "subagent", support.model)
  assert ask_model(context, lead.turn, "studio").0 == 200
  let part = split.part(support.fresh("Worker"), specialist(world))
  split.splits(context, lead.turn, [part])
  let #(worker, claim) = split.take(context, part.title)
  assert support.text_of(claim, "model") == support.model
  assert ask_model(context, worker, support.model)
    == #(409, "{\"error\":\"turn_limit_reached\"}")
  assert process.receive(sent, 0) == Ok("studio")
  assert process.receive(sent, 0) == Error(Nil)
  assert usage.turn_used(world.database, lead.turn.id, "") == Ok(#(340, 1))
}

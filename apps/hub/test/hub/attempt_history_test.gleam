//// History belongs to the card, not to the conversations of its starters.

import delegation
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/http
import gleam/json
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/api_session_support as browser
import hub/context.{Context}
import hub/delegation_support as split
import hub/goal_support as goal
import hub/model_choice_test
import hub/model_setting
import hub/support
import hub/team_board/shared
import hub/team_board_support.{type World, World} as board
import people
import task_threads
import tasks

fn history(body: String) -> List(#(Option(String), Option(Int))) {
  let entry = {
    use model <- decode.field("model", decode.optional(decode.string))
    use cost <- decode.field("cost_micro", decode.optional(decode.int))
    decode.success(#(model, cost))
  }
  let assert Ok(rows) =
    json.parse(body, decode.at(["attempts"], decode.list(entry)))
  rows
}

fn pay(world: World, turn: support.Turn) -> Nil {
  pay_for(world, turn, support.model)
}

fn pay_for(world: World, turn: support.Turn, model: String) -> Nil {
  let provider =
    support.provider(process.new_subject(), support.model, fn() { Nil })
  let assert #(200, _) =
    support.call(
      Context(..world.context, provider: Some(provider)),
      turn,
      turn.token,
      "model-calls",
      "model-1",
      support.model_body(model),
    )
  Nil
}

pub fn paid_siblings_do_not_inherit_the_leads_shared_bill_test() -> Nil {
  use world <- board.with_world
  let lead = split.lead(world)
  pay(world, lead.turn)
  let assert [left, right] as parts = split.two()
  split.splits(world.context, lead.turn, parts)
  let #(first, _) = split.take(world.context, left.title)
  let #(second, _) = split.take(world.context, right.title)
  pay(world, first)
  pay(world, second)
  let assert Ok([#(_, total)]) = world.context.turn_costs([lead.turn.id])
  assert total.settled_micro == 360
  let price = fn(id) { history(board.read(world, id)) }
  assert price(delegation.task_id(lead.turn.id, "split", 0))
    == [#(Some(support.model), None)]
  assert price(delegation.task_id(lead.turn.id, "split", 1))
    == [#(Some(support.model), None)]
  assert price(lead.task) == [#(Some(support.model), None)]
}

pub fn a_goal_keeps_its_budget_but_not_a_shared_attempt_price_test() -> Nil {
  use world <- board.with_world
  let #(id, marker) = goal.started(world, [])
  let #(lead, _) = goal.take(world, marker)
  pay(world, lead)
  let part = split.part(support.fresh("Executor"), "")
  split.splits(world.context, lead, [part])
  let #(worker, _) = split.take(world.context, part.title)
  pay(world, worker)
  let body = board.read(world, id)
  assert json.parse(body, decode.at(["cost_micro"], decode.int)) == Ok(240)
  assert history(body) == [#(Some(support.model), None)]
}

pub fn classic_cost_is_only_the_opening_turn_test() -> Nil {
  use world <- board.with_world
  let title = support.fresh("Classic")
  let assert #(200, created) =
    board.post(world, board.board_path(world.team), support.fresh("key"), [
      #("title", json.string(title)),
      #("assignee", json.string("agent")),
      #("model", json.string(support.model)),
    ])
  let id = board.text(created, ["task", "id"])
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  let #(first, _) = board.engine_takes(world, title)
  pay(world, first)
  board.complete(world, first, "Result")
  let name = board.text(board.read(world, id), ["run", "conversation"])
  let later = support.fresh("Private")
  board.say(world, name, later)
  let #(other, _) = board.engine_takes(world, later)
  pay(world, other)
  board.complete(world, other, "Not about this card")
  let body = board.read(world, id)
  assert history(body) == [#(Some(support.model), Some(120))]
  assert board.text(body, ["task", "model"]) == support.model
  assert board.text(body, ["task", "model_source"]) == "card"
  assert !string.contains(body, other.id)
  assert !string.contains(body, "Not about this card")
}

pub fn a_retry_keeps_the_previous_attempts_model_and_price_test() -> Nil {
  use world <- board.with_world
  let config = model_choice_test.settings()
  let assert [studio] = config.additional_models
  let provider = support.provider(process.new_subject(), "studio", fn() { Nil })
  let context =
    Context(..context.build(world.database, config, None), additional_models: [
      model_setting.Model(..studio, provider:),
    ])
  let world = World(..world, context: support.with_sandboxes(context))
  let title = support.fresh("Retry")
  let id = board.added(world, title, "agent")
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  let #(first, _) = board.engine_takes(world, title)
  pay(world, first)
  board.complete(world, first, "Result")
  let assert #(200, _) = board.act(world, id, "send_back", board.at(1))
  let path = board.board_path(world.team) <> "/" <> id <> "/model"
  let assert #(200, _) =
    board.post(world, path, support.fresh("k"), [
      #("model", json.string("studio")),
      ..board.at(1)
    ])
  let assert #(200, _) = board.act(world, id, "start", board.at(1))
  let #(second, _) = board.engine_takes(world, title)
  pay_for(world, second, "studio")
  board.complete(world, second, "Revision")
  assert history(board.read(world, id))
    == [#(Some(support.model), Some(120)), #(Some("studio"), Some(340))]
}

pub fn personal_attempts_do_not_charge_the_whole_shared_turn_test() -> Nil {
  use world <- board.with_world
  let #(context, user, _) = browser.company(world.context, "Planner")
  let marker = support.fresh("plan")
  let request =
    browser.message(user, marker, marker)
    |> browser.with_key(user.form_key)
  let assert #(202, _) = support.send(context, request)
  let #(turn, _) = board.engine_takes(world, marker)
  pay(world, turn)
  let assert #(200, created) =
    support.call(context, turn, turn.token, "tasks", "add", [
      #("action", json.string("add")),
      #("title", json.string("One of many")),
    ])
  let id = board.text(created, ["task", "id"])
  let assert #(200, _) =
    support.call(context, turn, turn.token, "tasks", "start", [
      #("action", json.string("start")),
      #("task", json.string(id)),
    ])
  let path = "/api/v1/board/" <> id <> "/attempts"
  let assert #(404, _) = board.get(world, path)
  let assert #(200, body) =
    support.send(context, browser.ask(user, http.Get, path))
  assert history(body) == [#(Some(support.model), None)]
  assert !string.contains(body, turn.id)
  assert !string.contains(body, "session/")
  board.complete(world, turn, "Done")
}

pub fn goal_attempt_counts_each_executor_and_judge_once_test() -> Nil {
  use world <- board.with_world
  let sends = process.new_subject()
  let world = goal.judged_by(world, [goal.not_met("More"), goal.met()], sends)
  let #(id, marker) = goal.started(world, [])
  let #(first, _) = goal.take(world, marker)
  pay(world, first)
  goal.finish(world, first, "Draft", [])
  goal.pass(world)
  let #(second, _) = goal.take(world, marker)
  pay(world, second)
  assert history(board.read(world, id)) == [#(Some(support.model), Some(360))]
  goal.finish(world, second, "Final", [])
  goal.pass(world)
  assert history(board.read(world, id)) == [#(Some(support.model), Some(480))]
}

pub fn a_persons_opening_in_a_reserved_name_is_not_card_spend_test() -> Nil {
  use world <- board.with_world
  let id = board.added(world, "Reserved", "agent")
  let marker = support.fresh("Private")
  board.say(world, shared.conversation_name(1, id), marker)
  let #(turn, _) = board.engine_takes(world, marker)
  pay(world, turn)
  board.complete(world, turn, "Private answer")
  let assert #(409, _) = board.act(world, id, "start", board.at(0))
  assert history(board.read(world, id)) == [#(Some(support.model), None)]
}

pub fn a_recovered_lease_has_no_second_charge_test() -> Nil {
  use world <- board.with_world
  let title = support.fresh("Recovered")
  let id = board.added(world, title, "agent")
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  let #(turn, _) = board.engine_takes(world, title)
  pay(world, turn)
  board.complete(world, turn, "Result")
  let scope = "team/" <> world.team
  let store = world.context.tasks
  let assert Ok(_) = tasks.heartbeat(store, scope, id, 1, 1)
  process.sleep(1100)
  let assert Ok(_) =
    task_threads.recover(
      store,
      scope,
      id,
      "agent/" <> people.local_user.id <> "/1",
      1,
      60,
      Some("agent"),
    )
  let assert Ok(_) = tasks.finish(store, scope, id, 2, Some("Result"))
  assert history(board.read(world, id))
    == [#(Some(support.model), Some(120)), #(Some(support.model), None)]
}

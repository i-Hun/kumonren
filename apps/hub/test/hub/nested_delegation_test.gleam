//// Nested delegation through the browser settings, engine and board routes.

import delegation
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/http
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/string
import hub/agent_support
import hub/api_session_support as browser
import hub/config.{Config}
import hub/context.{type Context}
import hub/delegation_support as split
import hub/model_choice_test
import hub/model_setting
import hub/send_support
import hub/support
import hub/team_board_support.{type World, World} as board
import sessions
import task_models
import usage
import wisp/simulate

const settings = "/api/v1/autonomy/delegation"

fn depth(context: Context, limit: Int) -> #(Int, String) {
  let user = browser.sign_in(context)
  browser.ask(user, http.Put, settings)
  |> browser.with_key(user.form_key)
  |> simulate.json_body(json.object([#("max_depth", json.int(limit))]))
  |> support.send(context, _)
}

fn read_depth(context: Context, user: browser.Browser) -> #(Int, String) {
  support.send(context, browser.ask(user, http.Get, settings))
}

fn background(
  context: Context,
  turn: support.Turn,
  call: String,
  work: delegation.Work,
) -> String {
  let args =
    split.arguments([work], 60)
    |> string.replace("\"parts\":", "\"background\":true,\"parts\":")
  split.named(context, turn, call, args) |> send_support.content
}

fn spawn(
  context: Context,
  turn: support.Turn,
  call: String,
  work: delegation.Work,
) -> String {
  let task = delegation.task_id(turn.id, call, 0)
  assert string.contains(background(context, turn, call, work), task)
  task
}

fn part(prefix: String) -> delegation.Work {
  split.part(support.fresh(prefix), "")
}

pub fn only_the_browser_sets_its_own_limit_and_new_people_default_to_one_test() -> Nil {
  use world <- board.with_world
  let context = world.context
  let user = browser.sign_in(context)
  let #(company, other, _) = browser.company(context, "Another person")
  assert read_depth(company, other) == #(200, "{\"max_depth\":1}")
  assert depth(context, -1) == #(422, "{\"error\":\"invalid_body\"}")
  assert depth(context, 2) == #(204, "")
  assert read_depth(context, user) == #(200, "{\"max_depth\":2}")
  assert read_depth(company, other) == #(200, "{\"max_depth\":1}")
  let bearer =
    simulate.request(http.Put, settings)
    |> simulate.header("authorization", "Bearer " <> support.access_token)
    |> simulate.json_body(json.object([#("max_depth", json.int(8))]))
  assert support.send(context, bearer) == #(403, "{\"error\":\"browser_only\"}")
  assert depth(context, 1) == #(204, "")
}

pub fn the_delegation_setting_rejects_unknown_fields_without_writing_test() -> Nil {
  use world <- board.with_world
  let #(context, user, _) =
    browser.company(world.context, "Delegation settings")
  let assert #(200, before) = read_depth(context, user)
  let request =
    browser.ask(user, http.Put, settings)
    |> browser.with_key(user.form_key)
    |> simulate.json_body(
      json.object([
        #("max_depth", json.int(8)),
        #("team", json.string(world.team)),
      ]),
    )
  assert support.send(context, request)
    == #(422, "{\"error\":\"invalid_body\"}")
  assert read_depth(context, user) == #(200, before)
}

pub fn a_second_level_can_work_but_a_third_cannot_split_test() -> Nil {
  use world <- split.with_board
  let context = world.context
  assert depth(context, 2) == #(204, "")
  let root = split.lead(world).turn
  let middle = part("Parent")
  let _ = spawn(context, root, "middle", middle)
  let #(parent, claim) = split.take(context, middle.title)
  assert list.contains(split.tools(claim), "split_task")
  let child = part("Nested")
  let _ = spawn(context, parent, "nested", child)
  let #(worker, claim) = split.take(context, child.title)
  assert !list.contains(split.tools(claim), "split_task")
  let extra = part("Too deep")
  assert split.split(context, worker, [extra])
    == #(403, "{\"error\":\"tool_denied\"}")
  assert split.tasks_named(world, extra.title) == 0
  split.finish(context, worker, "Nested result")
  assert depth(context, 1) == #(204, "")
}

pub fn lowering_the_limit_refuses_both_a_pending_claim_and_a_stale_split_grant_test() -> Nil {
  use world <- split.with_board
  let context = world.context
  assert depth(context, 2) == #(204, "")
  let root = split.lead(world).turn
  let middle = part("Parent")
  let _ = spawn(context, root, "middle", middle)
  let #(parent, _) = split.take(context, middle.title)
  let child = part("Pending")
  let task = spawn(context, parent, "nested", child)
  let assert Ok(Some(id)) =
    json.parse(background(context, parent, "nested", child), {
      use parts <- decode.field(
        "parts",
        decode.list(decode.at(["attempt"], decode.string)),
      )
      decode.success(list.first(parts) |> option.from_result)
    })
  assert board.status(world, task) == "running"
  assert depth(context, 1) == #(204, "")
  let extra = part("No new nested split")
  assert split.split(context, parent, [extra])
    == #(403, "{\"error\":\"tool_denied\"}")
  assert split.tasks_named(world, extra.title) == 0
  assert !split.claimable(context, child.title)
  assert sessions.read_turn(world.database, id)
    == Ok(sessions.Failed("delegation_depth"))
}

fn agent(world: World, tools: String) -> String {
  let name = support.fresh("agent")
  agent_support.publish(world.database, "company", name, 1, tools, "Help.")
  "company/" <> name
}

fn team_turn(world: World, fields: List(#(String, json.Json))) -> support.Turn {
  let marker = support.fresh("tree")
  let path =
    "/api/v1/teams/" <> world.team <> "/sessions/" <> marker <> "/messages"
  let assert #(202, _) =
    board.post(world, path, marker, [#("text", json.string(marker)), ..fields])
  split.take(world.context, marker).0
}

pub fn a_nested_helper_cannot_recover_tools_its_direct_parent_lacks_test() -> Nil {
  use world <- split.with_board
  let context = world.context
  assert depth(context, 2) == #(204, "")
  let wide = agent(world, "tools: [sandbox, split_task, send]\n")
  let narrow = agent(world, "tools: [sandbox, split_task]\n")
  let root = team_turn(world, [#("agent", json.string(wide))])
  let middle = split.part(support.fresh("Parent"), narrow)
  let _ = spawn(context, root, "middle", middle)
  let #(parent, _) = split.take(context, middle.title)
  let wider = split.part(support.fresh("Too wide"), wide)
  let refused = split.split(context, parent, [wider]) |> send_support.content
  assert string.contains(refused, "may do more than yours")
  assert split.tasks_named(world, wider.title) == 0
  let child = part("Nested")
  let _ = spawn(context, parent, "nested", child)
  let #(worker, claim) = split.take(context, child.title)
  assert split.tools(claim) == ["skills_read_only", "sandbox"]
  let assert Ok(#(_, name)) = string.split_once(wide, "/")
  agent_support.publish(
    world.database,
    "company",
    name,
    2,
    "tools: [sandbox, send]\n",
    "Do not delegate.",
  )
  assert support.call(
      context,
      worker,
      worker.token,
      "model-calls",
      "model-1",
      support.model_body(support.model),
    ).0
    == 409
  assert depth(context, 1) == #(204, "")
}

fn paid(world: World, sent: process.Subject(String)) -> Context {
  let config = model_choice_test.settings()
  let assert [studio] = config.additional_models
  let provider = fn(model) { support.provider(sent, model, fn() { Nil }) }
  let studio =
    model_setting.Model(
      ..studio,
      provider: provider("studio"),
      turn_request_limit: 4,
      turn_limit_micro: 1_000_000,
    )
  context.build(
    world.database,
    Config(..config, additional_models: [studio]),
    Some(provider(support.model)),
  )
  |> support.with_sandboxes
}

fn ask(
  context: Context,
  turn: support.Turn,
  key: String,
  model: String,
) -> #(Int, String) {
  support.call(
    context,
    turn,
    turn.token,
    "model-calls",
    key,
    support.model_body(model),
  )
}

pub fn a_nested_helper_can_use_the_roots_model_but_not_refill_its_budget_test() -> Nil {
  use world <- split.with_board
  let sent = process.new_subject()
  let context = paid(world, sent)
  let world = World(..world, context:)
  assert depth(context, 2) == #(204, "")
  let root = team_turn(world, [#("model", json.string("studio"))])
  let team = "team/" <> world.team
  let assert Ok(_) =
    task_models.configure_purpose(
      world.database,
      team,
      "subagent",
      Some(support.model),
      "direct-route",
    )
  let middle = part("Parent")
  let _ = spawn(context, root, "middle", middle)
  let #(parent, claim) = split.take(context, middle.title)
  assert support.text_of(claim, "model") == support.model
  assert ask(context, parent, "model-1", support.model).0 == 200
  let child = part("Nested")
  let _ = spawn(context, parent, "nested", child)
  let #(worker, claim) = split.take(context, child.title)
  assert support.text_of(claim, "model") == support.model
  assert ask(context, worker, "model-1", "studio").0 == 403
  let assert Ok(_) =
    task_models.configure_purpose(
      world.database,
      team,
      "subagent",
      Some("studio"),
      "nested-route",
    )
  let on_root = part("On root model")
  let _ = spawn(context, parent, "root-model", on_root)
  let #(other, claim) = split.take(context, on_root.title)
  assert support.text_of(claim, "model") == "studio"
  assert delegation.open_parts(world.database, root.id) == Ok(3)
  assert ask(context, other, "model-1", support.model).0 == 403
  assert ask(context, other, "model-1", "studio").0 == 200
  assert process.receive(sent, 0) == Ok(parent.id <> "/model-1")
  assert process.receive(sent, 0) == Ok(other.id <> "/model-1")

  use reopened <- support.with_database
  let rebuilt = paid(World(..world, database: reopened), sent)
  let results = process.new_subject()
  let ask_once = fn(on: Context, turn: support.Turn, model: String) {
    process.spawn(fn() {
      process.send(results, #(turn.id, ask(on, turn, "race", model)))
    })
  }
  let _ = ask_once(context, worker, support.model)
  let _ = ask_once(rebuilt, other, "studio")
  let assert Ok(first) = process.receive(results, 10_000)
  let assert Ok(second) = process.receive(results, 10_000)
  let assert [
    #(_, #(409, "{\"error\":\"turn_request_limit_reached\"}")),
    #(winner, answer),
  ] = list.sort([first, second], fn(a, b) { int.compare(b.1.0, a.1.0) })
  assert answer.0 == 200
  assert process.receive(sent, 0) == Ok(winner <> "/race")
  assert process.receive(sent, 0) == Error(Nil)

  use reopened <- support.with_database
  let rebuilt = paid(World(..world, database: reopened), sent)
  let #(winning_turn, model) = case winner == worker.id {
    True -> #(worker, support.model)
    False -> #(other, "studio")
  }
  assert ask(rebuilt, winning_turn, "race", model) == answer
  assert ask(rebuilt, worker, "one-more", support.model)
    == #(409, "{\"error\":\"turn_request_limit_reached\"}")
  assert process.receive(sent, 0) == Error(Nil)
  let assert Ok(#(_, 3)) = usage.turn_used(world.database, root.id, "")
  assert usage.turn_used(world.database, other.id, "") == Ok(#(0, 0))
  assert usage.turn_used(world.database, parent.id, "") == Ok(#(0, 0))
  assert usage.turn_used(world.database, worker.id, "") == Ok(#(0, 0))
  split.finish(context, worker, "Nested result")
  assert depth(context, 1) == #(204, "")
}

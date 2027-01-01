//// A card of a personal agent with a goal: the hub checks each result on the
//// disk of the card and sends the gaps back until the check passes.

import gleam/dynamic/decode
import gleam/erlang/process
import gleam/json
import gleam/string
import hub/goal_support as goal
import hub/support
import hub/team_board_support.{type World} as board

const root = "/api/v1/board"

fn create(world: World, plan: #(String, json.Json)) -> #(Int, String) {
  board.post(world, root, support.fresh("goal"), [
    #("title", json.string("Green tests")),
    #("assignee", json.string("agent")),
    // A card of the web starts once it has a model.
    #("model", json.string(support.model)),
    plan,
  ])
}

fn automatic(criterion: String) -> #(String, json.Json) {
  #(
    "check",
    json.object([
      #("by", json.string("automatic")),
      #("criterion", json.string(criterion)),
      #("check_command", json.string("make test")),
    ]),
  )
}

fn read(world: World, id: String) -> String {
  let assert #(200, body) = board.get(world, root <> "/" <> id)
  body
}

fn status(world: World, id: String) -> String {
  board.text(read(world, id), ["task", "status"])
}

fn sandbox(claimed: String) -> String {
  let assert Ok(name) =
    json.parse(claimed, decode.at(["sandbox", "name"], decode.string))
  name
}

pub fn a_personal_goal_runs_until_the_command_passes_on_one_disk_test() -> Nil {
  use world <- board.with_world
  let world =
    board.World(..world, context: support.with_sandboxes(world.context))
  let criterion = support.fresh("Tests pass")
  let assert #(200, made) = create(world, automatic(criterion))
  let id = board.text(made, ["task", "id"])
  goal.pass(world)
  let #(first, _) = goal.take(world, criterion)
  let #(_, claimed) = support.claim(world.context, first.claim_key)
  assert string.contains(claimed, "\"check\":{\"command\":\"make test\"")
  let disk = sandbox(claimed)
  goal.finish(world, first, "Done", goal.exited(1, "one test is red"))
  // Its turn is done, but a red command does not finish the card.
  goal.pass(world)
  assert status(world, id) == "running"
  let #(second, message) = goal.take(world, criterion)
  assert string.contains(message, "one test is red")
  let #(_, claimed) = support.claim(world.context, second.claim_key)
  assert string.contains(claimed, "\"check\":{\"command\":\"make test\"")
  assert sandbox(claimed) == disk
  goal.finish(world, second, "Fixed", goal.exited(0, "green"))
  goal.pass(world)
  assert status(world, id) == "review"
  let assert Ok(verdicts) =
    json.parse(
      read(world, id),
      decode.at(["cycles"], decode.list(decode.at(["verdict"], decode.string))),
    )
  assert verdicts == ["failed", "passed"]
}

pub fn a_personal_goal_without_a_command_is_judged_test() -> Nil {
  use world <- board.with_world
  let sends = process.new_subject()
  let world =
    goal.judged_by(world, [goal.not_met("no sources"), goal.met()], sends)
  let world =
    board.World(..world, context: support.with_sandboxes(world.context))
  let criterion = support.fresh("Sources")
  let assert #(200, made) =
    create(world, #(
      "plan",
      json.object([
        #("mode", json.string("goal")),
        #("criterion", json.string(criterion)),
      ]),
    ))
  let id = board.text(made, ["task", "id"])
  goal.pass(world)
  let #(first, _) = goal.take(world, criterion)
  goal.finish(world, first, "Draft", [])
  goal.pass(world)
  let #(second, message) = goal.take(world, criterion)
  assert string.contains(message, "no sources")
  goal.finish(world, second, "With sources", [])
  goal.pass(world)
  goal.pass(world)
  assert status(world, id) == "review"
}

pub fn the_chat_hands_the_agent_work_that_goes_on_until_a_command_passes_test() -> Nil {
  use world <- board.with_world
  let world =
    board.World(..world, context: support.with_sandboxes(world.context))
  let chat = support.claimed(world.context, support.fresh("origin"))
  let title = support.fresh("Make the tests green")
  let add = fn(fields) {
    support.call(world.context, chat, chat.token, "tasks", support.fresh("c"), [
      #("action", json.string("add")),
      #("title", json.string(title)),
      ..fields
    ])
  }
  // Only a card that the agent does is checked.
  let command = #("check_command", json.string("make test"))
  assert add([#("assignee", json.string("me")), command]).0 == 422
  let assert #(200, made) = add([#("assignee", json.string("agent")), command])
  let id = board.text(made, ["task", "id"])
  board.complete(world, chat, "Handed over")
  goal.pass(world)
  let #(turn, _) = goal.take(world, title)
  let #(_, claimed) = support.claim(world.context, turn.claim_key)
  assert string.contains(claimed, "\"check\":{\"command\":\"make test\"")
  goal.finish(world, turn, "Done", goal.exited(0, "green"))
  goal.pass(world)
  assert status(world, id) == "review"
}

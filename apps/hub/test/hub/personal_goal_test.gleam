//// A card of a personal agent with a goal: the hub checks each result on the
//// disk of the card and sends the gaps back until the check passes.

import gleam/dynamic/decode
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{None}
import gleam/string
import hub/autonomy
import hub/context.{Context}
import hub/goal_support as goal
import hub/support
import hub/team_board/settle
import hub/team_board/shared
import hub/team_board_support.{type World} as board
import identity
import people
import tasks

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

fn automatic(
  criterion: String,
  fields: List(#(String, json.Json)),
) -> #(String, json.Json) {
  #(
    "check",
    json.object([
      #("by", json.string("automatic")),
      #("criterion", json.string(criterion)),
      ..fields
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
  command_goal(expire_lease: False)
}

pub fn a_personal_goal_finishes_after_the_retry_reclaims_the_card_lease_test() -> Nil {
  command_goal(expire_lease: True)
}

fn command_goal(expire_lease expire: Bool) -> Nil {
  use world <- board.with_world
  let world =
    board.World(
      ..world,
      context: Context(..world.context, autonomy: autonomy.Read),
    )
  let criterion = support.fresh("Tests pass")
  let assert #(200, made) =
    create(world, automatic(criterion, [goal.command()]))
  let id = board.text(made, ["task", "id"])
  goal.pass(world)
  let #(first, _) = goal.take(world, criterion)
  let #(_, claimed) = support.claim(world.context, first.claim_key)
  assert string.contains(claimed, "\"check\":{\"command\":\"make test\"")
  let disk = sandbox(claimed)
  let session = session_of(world, first)
  assert precheck(world, first) == #(200, "{\"blocked\":false}")
  goal.finish(world, first, "Done", goal.exited(1, "one test is red"))
  // Its turn is done, but a red command does not finish the card.
  goal.pass(world)
  assert status(world, id) == "running"
  let scope = "person/" <> people.local_user.id
  let store = world.context.tasks
  let assert Ok(open) = tasks.get(store, scope, id)
  let revision = case expire {
    False -> open.claim_no
    True -> {
      let assert Ok(_) = tasks.heartbeat(store, scope, id, open.claim_no, 1)
      process.sleep(1100)
      let assert Ok(expired) = tasks.get(store, scope, id)
      assert expired.lease_expired
      open.claim_no + 1
    }
  }
  let #(second, message) = goal.take(world, criterion)
  assert string.contains(message, "one test is red")
  let #(_, claimed) = support.claim(world.context, second.claim_key)
  assert string.contains(claimed, "\"check\":{\"command\":\"make test\"")
  assert sandbox(claimed) == disk
  assert session_of(world, second) == session
  assert second.id != first.id
  assert precheck(world, second) == #(200, "{\"blocked\":false}")
  let assert Ok(retried) = tasks.get(store, scope, id)
  assert retried.claim_no == revision
  goal.finish(world, second, "Fixed", goal.exited(0, "green"))
  goal.pass(world)
  let result = read(world, id)
  assert board.text(result, ["task", "status"]) == "review"
  let cycle = {
    use origin <- decode.field("revision", decode.int)
    use verdict <- decode.field("verdict", decode.string)
    decode.success(#(origin, verdict))
  }
  assert json.parse(result, decode.at(["cycles"], decode.list(cycle)))
    == Ok([#(open.claim_no, "failed"), #(open.claim_no, "passed")])
}

pub fn a_judged_personal_goal_finishes_without_another_acceptance_in_full_autonomy_test() -> Nil {
  use world <- board.with_world
  let world =
    board.World(
      ..world,
      context: Context(..world.context, autonomy: autonomy.Full),
    )
  let sends = process.new_subject()
  let world =
    goal.judged_by(world, [goal.not_met("no sources"), goal.met()], sends)
  let criterion = support.fresh("Sources")
  let assert #(200, made) = create(world, automatic(criterion, []))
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
  assert status(world, id) == "done"
  assert support.count(sends) == 2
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

pub fn the_chat_hands_the_personal_agent_a_goal_for_the_judge_test() -> Nil {
  use world <- board.with_world
  let sends = process.new_subject()
  let world = goal.judged_by(world, [goal.met()], sends)
  let chat = support.claimed(world.context, support.fresh("origin"))
  let criterion = support.fresh("Totals include March")
  let assert #(200, made) =
    support.call(world.context, chat, chat.token, "tasks", "create", [
      #("action", json.string("add")),
      #("title", json.string("Export totals")),
      #("assignee", json.string("agent")),
      #("done_when", json.string(criterion)),
    ])
  board.complete(world, chat, "Handed over")
  goal.pass(world)
  let #(turn, _) = goal.take(world, criterion)
  let #(_, claimed) = support.claim(world.context, turn.claim_key)
  assert !string.contains(claimed, "\"check\"")
  goal.finish(world, turn, "March included", [])
  goal.pass(world)
  assert support.count(sends) == 1
  assert status(world, board.text(made, ["task", "id"])) == "review"
}

pub fn a_personal_goal_stops_after_its_last_cycle_test() -> Nil {
  use world <- board.with_world
  let criterion = support.fresh("Green tests")
  let assert #(200, made) =
    create(
      world,
      automatic(criterion, [
        goal.command(),
        #("max_cycles", json.int(2)),
      ]),
    )
  let id = board.text(made, ["task", "id"])
  goal.pass(world)
  let #(first, _) = goal.take(world, criterion)
  goal.finish(world, first, "Draft", goal.exited(1, "first failure"))
  goal.pass(world)
  let #(second, _) = goal.take(world, criterion)
  goal.finish(
    world,
    second,
    "Still fixing",
    goal.exited(1, "different failure"),
  )
  goal.pass(world)
  goal.pass(world)
  assert status(world, id) == "blocked"
  assert string.contains(read(world, id), "limit of 2 cycles")
  assert messages(world, first) == 2
}

pub fn a_personal_goal_does_not_retry_after_spending_its_budget_test() -> Nil {
  use world <- board.with_world
  let sends = process.new_subject()
  let world =
    goal.judged_by(world, [goal.not_met("Need another source")], sends)
  let criterion = support.fresh("Cite sources")
  let assert #(200, made) =
    create(world, automatic(criterion, [#("budget_micro", json.int(1))]))
  let id = board.text(made, ["task", "id"])
  goal.pass(world)
  let #(turn, _) = goal.take(world, criterion)
  goal.finish(world, turn, "Draft", [])
  goal.pass(world)
  goal.pass(world)
  assert support.count(sends) == 1
  assert status(world, id) == "blocked"
  assert board.text(read(world, id), ["stop_reason"])
    == "goal: the budget of the card is used up"
  assert messages(world, turn) == 1
}

pub fn a_reclaimed_personal_goal_keeps_its_sandbox_and_declaration_test() -> Nil {
  use world <- board.with_world
  let criterion = support.fresh("Green tests")
  let assert #(200, made) =
    create(world, automatic(criterion, [goal.command()]))
  let id = board.text(made, ["task", "id"])
  goal.pass(world)
  let #(first, _) = goal.take(world, criterion)
  let assert #(200, claim) = support.claim(world.context, first.claim_key)
  let disk = sandbox(claim)
  assert precheck(world, first) == #(200, "{\"blocked\":false}")
  let arguments = json.object([#("reason", json.string("No access"))])
  let assert #(200, _) =
    support.call(world.context, first, first.token, "send", "blocked", [
      #("call_id", json.string("blocked")),
      #("tool", json.string("card_blocked")),
      #("arguments", json.string(json.to_string(arguments))),
    ])
  let assert #(200, _) =
    support.call(world.context, first, first.token, "release", "release", [])
  let #(reclaimed, _) = goal.take(world, criterion)
  assert reclaimed.id == first.id
  let assert #(200, claim) = support.claim(world.context, reclaimed.claim_key)
  assert sandbox(claim) == disk
  assert json.parse(claim, decode.at(["check", "precheck"], decode.bool))
    == Ok(True)
  assert json.parse(claim, decode.at(["check", "blocked_prefix"], decode.bool))
    == Ok(True)
  assert precheck(world, first) == #(409, "{\"error\":\"claim_lost\"}")
  assert precheck(world, reclaimed) == #(200, "{\"blocked\":true}")
  goal.finish(world, reclaimed, "Blocked: a different reason", [])
  goal.pass(world)
  settle.pass(world.context)
  assert status(world, id) == "blocked"
  assert board.text(read(world, id), ["task", "block", "note"]) == "No access"
  assert unjudged(world, id)
}

pub fn a_personal_goal_with_the_blocked_prefix_never_calls_the_judge_test() -> Nil {
  use world <- board.with_world
  let sends = process.new_subject()
  let world = goal.judged_by(world, [goal.not_met("Retry")], sends)
  let criterion = support.fresh("Cite sources")
  let assert #(200, made) = create(world, automatic(criterion, []))
  let id = board.text(made, ["task", "id"])
  goal.pass(world)
  let #(turn, _) = goal.take(world, criterion)
  goal.finish(world, turn, "  Blocked: no sources", [])
  // Let the goal loop see the answer before normal settlement does.
  goal.pass(world)
  settle.pass(world.context)
  assert support.count(sends) == 0
  assert status(world, id) == "blocked"
  assert board.text(read(world, id), ["task", "block", "note"]) == "no sources"
  assert unjudged(world, id)
}

pub fn an_invalid_automatic_check_never_leaves_an_unchecked_card_test() -> Nil {
  use world <- board.with_world
  let title = support.fresh("Invalid goal")
  let fields = [
    #("title", json.string(title)),
    #("assignee", json.string("agent")),
    #("model", json.string(support.model)),
  ]
  let check = automatic("Tests pass", [#("max_cycles", json.int(0))])
  let assert #(422, _) =
    board.post(world, root, support.fresh("invalid-goal"), [check, ..fields])
  let assert #(200, listed) = board.get(world, root)
  let assert Ok(titles) =
    json.parse(
      listed,
      decode.at(["tasks"], decode.list(decode.at(["title"], decode.string))),
    )
  assert !list.contains(titles, title)
}

pub fn an_unchecked_personal_card_keeps_its_normal_human_handover_test() -> Nil {
  use world <- board.with_world
  let sends = process.new_subject()
  let world = goal.judged_by(world, [], sends)
  let title = support.fresh("Ordinary work")
  let assert #(200, made) =
    board.post(world, root, support.fresh("unchecked"), [
      #("title", json.string(title)),
      #("assignee", json.string("agent")),
      #("model", json.string(support.model)),
    ])
  let id = board.text(made, ["task", "id"])
  goal.pass(world)
  let #(turn, _) = goal.take(world, title)
  let #(_, claim) = support.claim(world.context, turn.claim_key)
  assert !string.contains(claim, "\"check\"")
  goal.finish(world, turn, "Done", [])
  goal.pass(world)
  settle.pass(world.context)
  assert status(world, id) == "review"
  assert support.count(sends) == 0
  assert messages(world, turn) == 1
}

fn messages(world: World, turn: support.Turn) -> Int {
  let assert Ok(entries) =
    shared.entries(world.context, session_of(world, turn))
  list.length(entries)
}

fn unjudged(world: World, id: String) -> Bool {
  json.parse(
    read(world, id),
    decode.at(
      ["cycles"],
      decode.list(decode.at(["verdict"], decode.optional(decode.string))),
    ),
  )
  == Ok([None])
}

fn precheck(world: World, turn: support.Turn) -> #(Int, String) {
  support.call(world.context, turn, turn.token, "pre-check", "pre-check", [])
}

fn session_of(world: World, turn: support.Turn) -> String {
  let assert Ok(grant) =
    identity.read_turn_token(
      world.context.turn_key,
      world.context.clock,
      turn.token,
    )
  grant.session_id
}

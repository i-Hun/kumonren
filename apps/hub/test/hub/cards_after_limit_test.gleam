//// A limit on spending pauses the work on a card and the check of its result:
//// both go on by themselves when there is money again.

import gleam/dynamic/decode
import gleam/erlang/process.{type Subject}
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import gleam/time/timestamp
import hub/context.{Context}
import hub/goal_support as goal
import hub/spend_limits
import hub/spending
import hub/support
import hub/team_board/settle
import hub/team_board_review_test as review
import hub/team_board_support.{type World} as board
import people
import tasks
import usage

const sleeping = #(409, "{\"error\":\"models_cooling\"}")

/// The local user is in the team of every test here, so each takes its own away.
fn limit(world: World, micro: Option(Int)) -> Nil {
  let assert Ok(_) =
    spending.limit_team(world.database, world.team, micro, spend_limits.Day)
  Nil
}

fn with_model(world: World, sends: Subject(String)) -> World {
  let provider = support.provider(sends, support.model, fn() { Nil })
  board.World(
    ..world,
    context: Context(..world.context, provider: Some(provider)),
  )
}

fn ask(world: World, turn: support.Turn) -> #(Int, String) {
  let body = support.model_body(support.model)
  support.call(world.context, turn, turn.token, "model-calls", "model-1", body)
}

/// As the engine: it gives the turn back until the hub wakes it.
fn sleeps(world: World, turn: support.Turn) -> Nil {
  assert ask(world, turn) == sleeping
  let assert #(200, _) =
    support.call(world.context, turn, turn.token, "wait", "wait", [])
  Nil
}

fn passes(world: World) -> Nil {
  use _ <- list.each([1, 2])
  goal.pass(world)
  settle.pass(world.context)
}

fn idle(world: World) -> Nil {
  assert support.claim(world.context, support.fresh("idle")).0 == 204
  Nil
}

fn waits_for_money(shown: String) -> Bool {
  string.contains(shown, "\"limit_looks_again_at\":\"")
}

pub fn a_card_without_money_goes_on_in_the_same_turn_test() -> Nil {
  use world <- board.with_world
  let sends = process.new_subject()
  let world = with_model(world, sends)
  let title = support.fresh("Costly")
  let id = board.added(world, title, "agent")
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  limit(world, Some(1))
  let #(turn, _) = goal.take(world, title)
  sleeps(world, turn)
  passes(world)
  idle(world)
  let shown = board.read(world, id)
  assert board.text(shown, ["task", "status"]) == "running"
  assert waits_for_money(shown)
  assert usage.turn_costs(world.database, [turn.id]) == Ok([])
  // A raise that is still too small is looked at once.
  limit(world, Some(2))
  let #(turn, _) = goal.take(world, title)
  sleeps(world, turn)
  idle(world)
  assert support.count(sends) == 0
  limit(world, None)
  let #(again, _) = goal.take(world, title)
  assert again.id == turn.id
  assert ask(world, again).0 == 200
  goal.finish(world, again, "Done", [])
  passes(world)
  let shown = board.read(world, id)
  assert board.text(shown, ["task", "status"]) == "review"
  assert !waits_for_money(shown)
  assert board.revision(world, id) == 1
}

pub fn a_personal_card_without_money_waits_and_can_be_stopped_test() -> Nil {
  use world <- board.with_world
  let world = with_model(world, process.new_subject())
  let limit = fn(micro) {
    let assert Ok(_) =
      spending.limit_person(
        world.database,
        people.local_user.id,
        micro,
        spend_limits.Month,
      )
    Nil
  }
  let title = support.fresh("Costly")
  let root = "/api/v1/board"
  let assert #(200, made) =
    board.post(world, root, support.fresh("k"), [
      #("title", json.string(title)),
      #("assignee", json.string("agent")),
      #("model", json.string(support.model)),
    ])
  let id = board.text(made, ["task", "id"])
  goal.pass(world)
  let #(turn, _) = goal.take(world, title)
  limit(Some(1))
  let answer = ask(world, turn)
  let waiting =
    support.call(world.context, turn, turn.token, "wait", "wait", [])
  passes(world)
  let assert #(200, shown) = board.get(world, root <> "/" <> id)
  let stop = [#("action", json.string("stop")), #("revision", json.int(1))]
  let url = root <> "/" <> id <> "/actions"
  let stopped = board.post(world, url, support.fresh("stop"), stop)
  // The limit would stop the other tests of this database.
  limit(None)
  assert answer == sleeping
  assert waiting.0 == 200
  assert board.text(shown, ["task", "status"]) == "running"
  assert waits_for_money(shown)
  assert stopped.0 == 200
  passes(world)
  let scope = "person/" <> people.local_user.id
  let assert Ok(card) = tasks.get(world.context.tasks, scope, id)
  assert card.status == tasks.Blocked
  let assert Some(block) = card.block
  assert block.code == Some("run_stopped")
  assert card.claim_no == 1
}

/// What frees no money ends the turn, and no change of a limit starts the card.
pub fn a_card_blocked_for_another_reason_stays_blocked_test() -> Nil {
  use world <- board.with_world
  let world = with_model(world, process.new_subject())
  let small = Context(..world.context, turn_limit_micro: 1)
  let title = support.fresh("Too large")
  let id = board.added(world, title, "agent")
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  let #(turn, _) = goal.take(world, title)
  let refused = ask(board.World(..world, context: small), turn)
  assert refused == #(409, "{\"error\":\"turn_limit_reached\"}")
  let code = #("code", json.string("turn_limit_reached"))
  let assert #(200, _) =
    support.call(world.context, turn, turn.token, "fail", "fail", [code])
  passes(world)
  limit(world, Some(1_000_000))
  limit(world, None)
  passes(world)
  idle(world)
  assert board.status(world, id) == "blocked"
}

/// Also a chat that works on a card of its own plan.
pub fn a_chat_is_told_at_once_that_there_is_no_money_test() -> Nil {
  use world <- board.with_world
  let world = with_model(world, process.new_subject())
  let turn = support.claimed(world.context, support.fresh("chat"))
  let plan = fn(key, fields) {
    support.call(world.context, turn, turn.token, "tasks", key, fields)
  }
  let assert #(200, made) =
    plan("add", [
      #("action", json.string("add")),
      #("title", json.string("My step")),
    ])
  let id = board.text(made, ["task", "id"])
  let assert #(200, _) =
    plan("start", [
      #("action", json.string("start")),
      #("task", json.string(id)),
    ])
  limit(world, Some(1))
  let answer = ask(world, turn)
  limit(world, None)
  assert answer == #(409, "{\"error\":\"team_limit_reached\"}")
}

pub fn a_judge_without_money_judges_later_test() -> Nil {
  use world <- board.with_world
  let sends = process.new_subject()
  let world = goal.judged_by(world, [goal.met()], sends)
  let #(id, criterion) = goal.started(world, [])
  let #(turn, _) = goal.take(world, criterion)
  goal.finish(world, turn, "With sources", [])
  limit(world, Some(1))
  passes(world)
  let shown = board.read(world, id)
  assert board.text(shown, ["task", "status"]) == "running"
  assert waits_for_money(shown)
  assert goal.verdicts(world, id) == ["open"]
  assert support.count(sends) == 0
  limit(world, None)
  passes(world)
  assert board.status(world, id) == "review"
  assert goal.verdicts(world, id) == ["passed"]
  assert support.count(sends) == 1
  assert board.revision(world, id) == 1
}

pub fn a_result_whose_judge_the_card_cannot_pay_goes_to_a_person_test() -> Nil {
  use world <- board.with_world
  let sends = process.new_subject()
  // The turn itself spends the budget of the card.
  let world = goal.judged_by(world, ["An answer", "An answer"], sends)
  use #(action, after) <- list.each([
    #("accept", "done"),
    #("send_back", "ready"),
  ])
  let #(id, criterion) = goal.started(world, [#("budget_micro", json.int(1))])
  let #(turn, _) = goal.take(world, criterion)
  let assert #(200, _) = ask(world, turn)
  goal.finish(world, turn, "With sources", [])
  passes(world)
  let shown = board.read(world, id)
  assert board.text(shown, ["task", "status"]) == "review"
  assert string.contains(shown, "With sources")
  assert board.text(shown, ["check", "handoff", "code"]) == "review_budget"
  let assert #(200, _) = board.act(world, id, action, board.at(1))
  assert board.status(world, id) == after
  assert support.count(sends) == 1
}

pub fn a_result_whose_judge_had_no_money_in_time_goes_to_a_person_test() -> Nil {
  use world <- board.with_world
  let sends = process.new_subject()
  let world = goal.judged_by(world, [], sends)
  let #(now, _) =
    timestamp.system_time() |> timestamp.to_unix_seconds_and_nanoseconds
  let #(id, criterion) = goal.started(world, [#("deadline", json.int(now + 3))])
  let #(turn, _) = goal.take(world, criterion)
  goal.finish(world, turn, "With sources", [])
  limit(world, Some(1))
  goal.pass(world)
  let waiting = board.read(world, id)
  process.sleep(3100)
  passes(world)
  let shown = board.read(world, id)
  limit(world, None)
  assert board.text(waiting, ["task", "status"]) == "running"
  assert waits_for_money(waiting)
  assert !waits_for_money(shown)
  assert board.text(shown, ["task", "status"]) == "review"
  assert board.text(shown, ["check", "handoff", "code"]) == "review_deadline"
  assert support.count(sends) == 0
}

pub fn a_reviewer_cannot_accept_in_place_of_an_unpaid_goal_judge_test() -> Nil {
  use world <- board.with_world
  let sends = process.new_subject()
  let world = review.autonomous(goal.judged_by(world, [], sends))
  let body = review.policy(review.reviewer(world), 3, 4_000_000_000, 500)
  let title = support.fresh("Export")
  let #(now, _) =
    timestamp.system_time() |> timestamp.to_unix_seconds_and_nanoseconds
  let plan =
    json.object([
      #("mode", json.string("goal")),
      #("criterion", json.string("Export the totals")),
      #("deadline", json.int(now + 3)),
    ])
  let assert #(200, made) =
    board.post(world, board.board_path(world.team), support.fresh("k"), [
      #("title", json.string(title)),
      #("assignee", json.string("agent")),
      #("body", json.string(body)),
      #("plan", plan),
    ])
  let id = board.text(made, ["task", "id"])
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  let #(worker, _) = goal.take(world, title)
  goal.finish(world, worker, review.result, [])
  limit(world, Some(1))
  goal.pass(world)
  let waiting = board.read(world, id)
  process.sleep(3100)
  passes(world)
  limit(world, None)
  passes(world)
  assert waits_for_money(waiting)
  assert support.count(sends) == 0
  let shown = board.read(world, id)
  assert board.text(shown, ["task", "status"]) == "review"
  assert string.contains(shown, review.result)
  let missing = decode.at(["check", "missing"], decode.list(decode.string))
  assert json.parse(shown, missing) == Ok(["person"])
  assert board.text(shown, ["check", "handoff", "code"]) == "review_deadline"
  idle(world)
  let assert #(200, _) = board.act(world, id, "accept", board.at(1))
  assert board.status(world, id) == "done"
}

pub fn a_reviewer_without_money_reviews_later_test() -> Nil {
  use world <- board.with_world
  let world = review.autonomous(with_model(world, process.new_subject()))
  let #(id, worker) = review.start(world, 3)
  board.complete(world, worker, review.result)
  settle.pass(world.context)
  let #(turn, header) = review.take(world, id, 1)
  limit(world, Some(1))
  sleeps(world, turn)
  passes(world)
  idle(world)
  let shown = board.read(world, id)
  assert board.text(shown, ["task", "status"]) == "review"
  assert waits_for_money(shown)
  limit(world, None)
  let #(turn, _) = review.take(world, id, 1)
  assert ask(world, turn).0 == 200
  goal.finish(world, turn, header <> review.approve, [])
  passes(world)
  assert board.status(world, id) == "done"
}

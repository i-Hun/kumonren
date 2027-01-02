import gleam/dict
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/agent_support
import hub/automation_quarantine_test as quarantine
import hub/autonomy
import hub/context.{Context}
import hub/goal_model_test
import hub/model_choice_test
import hub/openapi_broken as broken
import hub/support
import hub/team_board/settle
import hub/team_board_support.{type World, World} as board
import sessions
import task_models
import usage

pub fn autonomous(world: World) -> World {
  World(..world, context: Context(..world.context, autonomy: autonomy.Full))
}

pub fn policy(
  reviewer: String,
  attempts: Int,
  deadline: Int,
  budget: Int,
) -> String {
  let config =
    json.object([
      #("reviewer", json.string(reviewer)),
      #("checks", json.array(["totals", "rounding"], json.string)),
      #("max_attempts", json.int(attempts)),
      #("deadline", json.int(deadline)),
      #("budget_micro", json.int(budget)),
    ])
  "[agent-review]\n" <> json.to_string(config) <> "\nExport the totals."
}

pub fn create(world: World, title: String, body: String) -> #(Int, String) {
  board.post(world, board.board_path(world.team), support.fresh("create"), [
    #("title", json.string(title)),
    #("assignee", json.string("agent")),
    #("body", json.string(body)),
  ])
}

pub fn reviewer(world: World) -> String {
  let name = support.fresh("reviewer")
  agent_support.publish(
    world.database,
    "company",
    name,
    1,
    "",
    "Check the export.",
  )
  "company/" <> name
}

pub fn start(world: World, attempts: Int) -> #(String, support.Turn) {
  start_with_reviewer(world, attempts, reviewer(world))
}

fn start_with_reviewer(
  world: World,
  attempts: Int,
  reviewer: String,
) -> #(String, support.Turn) {
  let title = support.fresh("Export")
  let body = policy(reviewer, attempts, 4_000_000_000, 500)
  let assert #(200, created) = create(world, title, body)
  let id = board.text(created, ["task", "id"])
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  let #(worker, _) = board.engine_takes(world, title)
  #(id, worker)
}

pub const result = "Test result: all passed. I approve revision 1."

pub fn restart(world: World) -> World {
  autonomous(
    World(
      ..world,
      context: support.with_sandboxes(support.hub(world.database, None)),
    ),
  )
}

pub fn parallel(world: World) -> Nil {
  use db <- support.with_database
  let other = restart(World(..world, database: db))
  let done = process.new_subject()
  process.spawn(fn() {
    settle.pass(other.context)
    process.send(done, Nil)
  })
  settle.pass(world.context)
  let assert Ok(Nil) = process.receive(done, 20_000)
  Nil
}

pub fn take(
  world: World,
  id: String,
  revision: Int,
) -> #(support.Turn, String) {
  let #(turn, prompt) = board.engine_takes(world, "Review " <> id)
  let assert Ok(#(_, rest)) = string.split_once(prompt, "\n")
  let assert Ok(#(header, _)) = string.split_once(rest, "\n")
  assert string.starts_with(
    header,
    "Revision: " <> int.to_string(revision) <> " ",
  )
  assert string.contains(prompt, "totals")
  assert string.contains(prompt, "rounding")
  assert string.contains(prompt, "Test result:")
  #(turn, header)
}

pub const approve = "\nApprove\nPASS totals\nPASS rounding\nFeedback: correct"

pub fn answer(world: World, turn: support.Turn, text: String) -> Nil {
  board.complete(
    world,
    turn,
    json.to_string(json.object([#("text", json.string(text))])),
  )
}

pub fn settlement_routes_an_opted_in_submission_to_review_test() -> Nil {
  use world <- board.with_world
  let world = autonomous(world)
  let #(id, worker) = start(world, 3)
  board.complete(world, worker, result)
  settle.pass(world.context)
  assert board.status(world, id) == "review"
  assert board.act(world, id, "accept", board.at(1)).0 == 409
  let world = restart(world)
  parallel(world)
  let #(review, header) = take(world, id, 1)
  assert support.claim(world.context, support.fresh("extra")).0 == 204
  answer(world, review, header <> approve)
  parallel(world)
  let shown = board.read(world, id)
  assert board.text(shown, ["task", "status"]) == "done"
  assert string.contains(shown, "\"answer\":\"accepted\"")
  assert board.revision(world, id) == 1
}

pub fn a_review_keeps_its_own_route_when_the_setting_changes_before_claim_test() -> Nil {
  use world <- board.with_world
  let sends = process.new_subject()
  let world = autonomous(goal_model_test.routed(world, "review", sends))
  let #(id, worker) = start(world, 3)
  board.complete(world, worker, result)
  settle.pass(world.context)
  goal_model_test.clear(world, "review")
  let #(review, header) = take(world, id, 1)
  let call = fn(model) {
    support.call(
      world.context,
      review,
      review.token,
      "model-calls",
      "model-1",
      support.model_body(model),
    )
  }
  assert call(support.model).0 == 403
  assert call("studio").0 == 200
  assert usage.turn_costs(world.database, [review.id])
    == Ok([#(review.id, usage.TurnCost(340, 0))])
  answer(world, review, header <> approve)
  settle.pass(world.context)
  assert board.status(world, id) == "done"
}

fn with_studio(world: World) -> World {
  let ctx = context.build(world.database, model_choice_test.settings(), None)
  autonomous(World(..world, context: support.with_sandboxes(ctx)))
}

pub fn a_planned_review_uses_the_submission_model_and_counts_both_turns_once_test() -> Nil {
  use world <- board.without_model
  let world = with_studio(world)
  let title = support.fresh("Export")
  let card =
    json.object([
      #("title", json.string(title)),
      #("assignee", json.string("agent")),
      #("body", json.string(policy(reviewer(world), 3, 4_000_000_000, 500))),
    ])
  let assert #(200, made) =
    board.post(world, board.board_path(world.team) <> "/plan", "plan", [
      #("model", json.string("studio")),
      #("cards", json.preprocessed_array([card])),
    ])
  let assert Ok([id]) =
    json.parse(
      made,
      decode.at(["tasks"], decode.list(decode.at(["id"], decode.string))),
    )
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  let #(worker, _) = board.engine_takes(world, title)
  board.complete(world, worker, result)
  settle.pass(world.context)
  let #(review, header) = take(world, id, 1)
  let assert #(200, claim) = support.claim(world.context, review.claim_key)
  assert support.text_of(claim, "model") == "studio"
  assert task_models.for_turn(world.database, review.id)
    == Ok(Some(Some("studio")))
  answer(world, review, header <> approve)
  let ctx =
    Context(..world.context, turn_costs: fn(ids) {
      Ok(
        list.map(ids, fn(turn) {
          #(turn, case turn == worker.id {
            True -> usage.TurnCost(23, 0)
            False -> usage.TurnCost(0, 17)
          })
        }),
      )
    })
  settle.pass(ctx)
  let detail = board.read(World(..world, context: ctx), id)
  assert board.text(detail, ["task", "status"]) == "done"
  assert json.parse(detail, decode.at(["cost_micro"], decode.int)) == Ok(40)
  let attempt = decode.at(["cost_micro"], decode.int)
  assert json.parse(detail, decode.at(["attempts"], decode.list(attempt)))
    == Ok([40])
}

pub fn a_review_retry_cannot_spend_on_a_changed_board_model_without_confirmation_test() -> Nil {
  use world <- board.with_world
  let world = with_studio(world)
  let #(id, worker) = start(world, 3)
  let assert Ok(_) =
    task_models.configure(
      world.database,
      "team/" <> world.team,
      Some("studio"),
      "change",
    )
  board.complete(world, worker, result)
  settle.pass(world.context)
  let #(review, header) = take(world, id, 1)
  assert task_models.for_turn(world.database, review.id)
    == Ok(Some(Some(support.model)))
  answer(
    world,
    review,
    header <> "\nChanges\nFAIL totals\nPASS rounding\nFeedback: fix totals",
  )
  settle.pass(world.context)
  settle.pass(world.context)
  assert board.status(world, id) == "ready"
  assert board.revision(world, id) == 1
  let assert #(200, _) = board.act(world, id, "start", board.at(1))
  let #(next, _) = board.engine_takes(world, "fix totals")
  assert task_models.for_turn(world.database, next.id)
    == Ok(Some(Some("studio")))
}

pub fn a_removed_submission_model_never_opens_an_operator_review_test() -> Nil {
  use world <- board.without_model
  let world = with_studio(world)
  let assert Ok(_) =
    task_models.configure(
      world.database,
      "team/" <> world.team,
      Some("studio"),
      "initial",
    )
  let #(id, worker) = start(world, 3)
  board.complete(world, worker, result)
  let world = restart(world)
  settle.pass(world.context)
  let shown = board.read(world, id)
  assert string.contains(board.text(shown, ["stop_reason"]), "model")
  assert support.claim(world.context, support.fresh("extra")).0 == 204
}

pub fn reviewer_failure_does_not_disclose_the_payers_limit_test() -> Nil {
  use world <- board.with_world
  let world = autonomous(world)
  let #(id, worker) = start(world, 3)
  board.complete(world, worker, result)
  settle.pass(world.context)
  settle.pass(world.context)
  let #(turn, _) = take(world, id, 1)
  let assert Ok(_) =
    sessions.fail_turn(
      world.context.turns,
      turn_id: turn.id,
      claim_number: 1,
      code: "person_limit_reached",
    )
  settle.pass(world.context)
  let shown = board.read(world, id)
  assert board.text(shown, ["stop_reason"]) == "review: reviewer turn failed"
  let assert Ok(check) =
    json.parse(
      shown,
      decode.at(["check"], decode.dict(decode.string, decode.dynamic)),
    )
  assert !dict.has_key(check, "handoff")
  let steps = decode.list(decode.string)
  assert json.parse(shown, decode.at(["check", "by"], steps))
    == Ok(["reviewer"])
  assert json.parse(shown, decode.at(["check", "missing"], steps))
    == Ok(["reviewer"])
  assert !string.contains(shown, "person_limit_reached")
  assert board.act(world, id, "accept", board.at(1)).0 == 409
}

pub fn quarantining_a_running_reviewer_keeps_the_card_held_test() -> Nil {
  use world <- board.with_world
  let world = autonomous(world)
  let name = quarantine.publish(world)
  let #(id, worker) = start_with_reviewer(world, 3, "company/" <> name)
  board.complete(world, worker, result)
  settle.pass(world.context)
  let #(review, _) = take(world, id, 1)
  quarantine.change(world, name, True)
  let assert #(200, _) =
    support.call(world.context, review, review.token, "stopped", "stopped", [])
  settle.pass(world.context)
  let shown = board.read(world, id)
  assert board.text(shown, ["stop_reason"]) == "review: agent quarantined"
  assert board.act(world, id, "accept", board.at(1)).0 == 409
}

pub fn passing_checks_on_a_different_revision_do_not_count_test() -> Nil {
  use world <- board.with_world
  let world = autonomous(world)
  let #(id, worker) = start(world, 2)
  board.complete(world, worker, result)
  settle.pass(world.context)
  let #(turn, header) = take(world, id, 1)
  answer(world, turn, header <> "-other" <> approve)
  settle.pass(world.context)
  let shown = board.read(world, id)
  assert board.text(shown, ["stop_reason"])
    == "review: stale or missing submission revision"
  assert board.act(world, id, "accept", board.at(1)).0 == 409
}

pub fn failed_check_restarts_the_same_card_once_after_an_interrupted_start_test() -> Nil {
  use world <- board.with_world
  let world = autonomous(world)
  let #(id, worker) = start(world, 3)
  board.complete(world, worker, result)
  settle.pass(world.context)
  let #(review, header) = take(world, id, 1)
  answer(
    world,
    review,
    header <> "\nApprove\nPASS totals\nFAIL rounding\nFeedback: fix cents",
  )
  let away = broken.accept_fails(world.context, sessions.TryAgain)
  settle.pass(away)
  settle.pass(away)
  let world = restart(world)
  parallel(world)
  let #(next, message) = board.engine_takes(world, "fix cents")
  assert string.contains(message, "rounding")
  assert string.contains(message, result)
  assert board.revision(world, id) == 2
  assert support.claim(world.context, support.fresh("extra")).0 == 204
  board.complete(world, next, "Test result: cents correct")
  settle.pass(world.context)
  let #(review, current) = take(world, id, 2)
  assert current != header
  answer(world, review, header <> approve)
  settle.pass(world.context)
  let shown = board.read(world, id)
  assert board.text(shown, ["task", "status"]) != "done"
  assert string.contains(board.text(shown, ["stop_reason"]), "stale")
  assert string.contains(shown, "fix cents")
}

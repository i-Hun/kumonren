import autonomy_ceiling
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/agent_support
import hub/autonomy
import hub/context.{Context}
import hub/goal_model_test
import hub/model_choice_test
import hub/openapi_broken as broken
import hub/support
import hub/team_board/settle
import hub/team_board/shared
import hub/team_board_support.{type World, World} as board
import identity
import people
import person_autonomy
import sessions
import storage
import task_assignments
import task_models
import tasks
import usage

fn autonomous(world: World) -> World {
  World(..world, context: Context(..world.context, autonomy: autonomy.Full))
}

fn policy(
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

fn create(world: World, title: String, body: String) -> #(Int, String) {
  board.post(world, board.board_path(world.team), support.fresh("create"), [
    #("title", json.string(title)),
    #("assignee", json.string("agent")),
    #("body", json.string(body)),
  ])
}

fn reviewer(world: World) -> String {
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

fn start(world: World, attempts: Int) -> #(String, support.Turn) {
  let title = support.fresh("Export")
  let body = policy(reviewer(world), attempts, 4_000_000_000, 500)
  let assert #(200, created) = create(world, title, body)
  let id = board.text(created, ["task", "id"])
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  let #(worker, _) = board.engine_takes(world, title)
  #(id, worker)
}

const result = "Test result: all passed. I approve revision 1."

fn restart(world: World) -> World {
  autonomous(
    World(
      ..world,
      context: support.with_sandboxes(support.hub(world.database, None)),
    ),
  )
}

fn parallel(world: World) -> Nil {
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

fn take(world: World, id: String, revision: Int) -> #(support.Turn, String) {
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

const approve = "\nApprove\nPASS totals\nPASS rounding\nFeedback: correct"

fn answer(world: World, turn: support.Turn, text: String) -> Nil {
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
  assert string.contains(shown, "review: reviewer turn failed")
  assert !string.contains(shown, "person_limit_reached")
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
  assert board.text(shown, ["task", "status"]) != "done"
  assert string.contains(board.text(shown, ["stop_reason"]), "stale")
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

pub fn missing_worker_evidence_and_missing_check_cannot_pass_test() -> Nil {
  use world <- board.with_world
  let world = autonomous(world)
  let #(id, worker) = start(world, 2)
  board.complete(world, worker, "Approve\nPASS totals\nPASS rounding")
  settle.pass(world.context)
  assert board.status(world, id) == "blocked"
  let #(id, worker) = start(world, 2)
  board.complete(world, worker, result)
  settle.pass(world.context)
  let #(review, header) = take(world, id, 1)
  answer(world, review, header <> "\nApprove\nPASS totals\nFeedback: ok")
  settle.pass(world.context)
  let shown = board.read(world, id)
  assert board.text(shown, ["task", "status"]) != "done"
  assert string.contains(board.text(shown, ["stop_reason"]), "missing")
}

pub fn human_return_replays_only_against_its_own_revision_test() -> Nil {
  use world <- board.with_world
  let world = autonomous(world)
  let #(id, worker) = start(world, 2)
  board.complete(world, worker, result)
  assert board.status(world, id) == "review"
  let back = [#("note", json.string("Check refunds")), ..board.at(1)]
  let assert #(200, _) = board.act_as(world, world.bo, id, "send_back", back)
  parallel(world)
  let #(next, _) = board.engine_takes(world, "Check refunds")
  let assert #(200, _) = board.act_as(world, world.bo, id, "send_back", back)
  board.complete(world, next, "Test result: refund export")
  settle.pass(world.context)
  let #(review, header) = take(world, id, 2)
  answer(
    world,
    review,
    header <> "\nChanges\nPASS totals\nPASS rounding\nFeedback: wrong currency",
  )
  settle.pass(world.context)
  settle.pass(world.context)
  let shown = board.read(world, id)
  assert string.contains(board.text(shown, ["stop_reason"]), "attempt limit")
  assert string.contains(shown, "wrong currency")
  assert string.contains(shown, "refund export")
  assert string.contains(shown, "Check refunds")
  assert board.revision(world, id) == 2
  assert board.act(world, id, "start", board.at(2)).0 == 409
}

/// A reviewer that answers in another form must not leave a card that nobody
/// can move: the person takes it over.
pub fn a_card_whose_review_stops_goes_to_the_person_test() -> Nil {
  use #(world, id) <- stopped_by_the_reviewer
  assert board.act(world, id, "accept", board.at(1)).0 == 200
  assert board.status(world, id) == "done"
}

pub fn the_person_may_return_a_card_whose_review_stopped_test() -> Nil {
  use #(world, id) <- stopped_by_the_reviewer
  assert board.act(
      world,
      id,
      "send_back",
      list.append(board.at(1), [#("note", json.string("Again"))]),
    ).0
    == 200
  assert board.status(world, id) == "ready"
  assert !string.contains(board.read(world, id), "review_stop")
}

pub fn a_returned_card_is_reviewed_by_the_agent_again_test() -> Nil {
  use #(world, id) <- stopped_by_the_reviewer
  let back = [#("note", json.string("Again")), ..board.at(1)]
  assert board.act(world, id, "send_back", back).0 == 200
  let assert #(200, _) = board.act(world, id, "start", board.at(1))
  let #(next, _) = board.engine_takes(world, "Again")
  board.complete(world, next, "Test result: again")
  settle.pass(world.context)
  let #(review, header) = take(world, id, 2)
  assert board.act(world, id, "accept", board.at(2)).0 == 409
  answer(world, review, header <> approve)
  settle.pass(world.context)
  assert board.status(world, id) == "done"
}

fn stopped_by_the_reviewer(run: fn(#(World, String)) -> Nil) -> Nil {
  use world <- board.with_world
  let world = autonomous(world)
  let #(id, worker) = start(world, 3)
  board.complete(world, worker, result)
  settle.pass(world.context)
  let #(review, header) = take(world, id, 1)
  answer(world, review, header <> "\n**Approve**")
  settle.pass(world.context)
  settle.pass(world.context)
  assert board.status(world, id) == "review"
  assert string.contains(board.read(world, id), "review_stop")
  run(#(world, id))
}

pub fn repeated_failure_stops_before_the_attempt_limit_test() -> Nil {
  use world <- board.with_world
  let world = autonomous(world)
  let #(id, worker) = start(world, 5)
  board.complete(world, worker, result)
  settle.pass(world.context)
  let reject = fn(revision) {
    let #(turn, header) = take(world, id, revision)
    answer(
      world,
      turn,
      header
        <> "\nChanges\nPASS totals\nPASS rounding\nFeedback: missing discounts",
    )
    settle.pass(world.context)
    settle.pass(world.context)
  }
  reject(1)
  let #(next, _) = board.engine_takes(world, "missing discounts")
  board.complete(world, next, "Test result: different figures")
  settle.pass(world.context)
  reject(2)
  assert string.contains(
    board.text(board.read(world, id), ["stop_reason"]),
    "repeated failure",
  )
  assert board.revision(world, id) == 2
}

pub fn held_and_settled_cost_and_deadline_stop_review_test() -> Nil {
  use world <- board.with_world
  let world = autonomous(world)
  use reason <- list.each(["budget", "deadline"])
  let #(id, worker) = start(world, 3)
  board.complete(world, worker, result)
  settle.pass(world.context)
  let #(review, header) = take(world, id, 1)
  answer(world, review, header <> approve)
  let context = case reason {
    "budget" ->
      Context(..world.context, turn_costs: fn(ids) {
        Ok(
          list.map(ids, fn(turn) {
            #(turn, case turn == worker.id {
              True -> usage.TurnCost(200, 0)
              False -> usage.TurnCost(0, 300)
            })
          }),
        )
      })
    _ -> Context(..world.context, clock: identity.clock(fn() { 4_000_000_000 }))
  }
  settle.pass(context)
  let shown = board.read(restart(world), id)
  assert string.contains(board.text(shown, ["stop_reason"]), reason)
  assert board.text(shown, ["task", "status"]) != "done"
  assert string.contains(shown, result)
}

pub fn a_human_return_stops_the_review_and_the_next_revision_can_pass_test() -> Nil {
  use world <- board.with_world
  let world = autonomous(world)
  let #(id, worker) = start(world, 2)
  board.complete(world, worker, result)
  settle.pass(world.context)
  let #(old, _) = take(world, id, 1)
  let back = [#("note", json.string("Include tax")), ..board.at(1)]
  let assert #(200, _) = board.act_as(world, world.bo, id, "send_back", back)
  let assert #(200, _) =
    support.call(world.context, old, old.token, "stopped", "stopped", [])
  parallel(world)
  let #(next, _) = board.engine_takes(world, "Include tax")
  board.complete(world, next, "Test result: included tax")
  parallel(world)
  let #(review, header) = take(world, id, 2)
  let assert #(200, _) = board.act_as(world, world.bo, id, "send_back", back)
  answer(world, review, header <> approve)
  parallel(world)
  assert board.status(world, id) == "done"
  assert board.revision(world, id) == 2
}

pub fn a_departed_starter_cannot_launch_a_reviewer_test() -> Nil {
  use world <- board.with_world
  let world = autonomous(world)
  let body = policy(reviewer(world), 2, 4_000_000_000, 500)
  let assert #(200, created) = create(world, "Refund report", body)
  let id = board.text(created, ["task", "id"])
  let assert #(200, _) = board.act_as(world, world.bo, id, "start", board.at(0))
  let #(worker, _) = board.engine_takes(world, "Refund report")
  board.complete(world, worker, result)
  board.leave(world, world.bo.id)
  settle.pass(world.context)
  assert string.contains(
    board.text(board.read(world, id), ["stop_reason"]),
    "authorized",
  )
  assert support.claim(world.context, support.fresh("extra")).0 == 204
}

pub fn deadline_stops_an_active_worker_test() -> Nil {
  use world <- board.with_world
  let world = autonomous(world)
  let #(id, worker) = start(world, 3)
  settle.pass(
    Context(..world.context, clock: identity.clock(fn() { 4_000_000_000 })),
  )
  assert board.status(world, id) == "blocked"
  assert string.contains(
    board.text(board.read(world, id), ["stop_reason"]),
    "deadline",
  )
  let assert #(200, _) =
    support.call(world.context, worker, worker.token, "stopped", "stopped", [])
  Nil
}

pub fn review_is_opt_in_and_cannot_replace_required_human_acceptance_test() -> Nil {
  use world <- board.with_world
  let name = reviewer(world)
  let body = policy(name, 2, 4_000_000_000, 500)
  assert create(world, support.fresh("read"), body).0 == 422
  let id = board.added(world, "Ordinary", "agent")
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  let #(worker, _) = board.engine_takes(world, "Ordinary")
  board.complete(world, worker, body <> "\n" <> result)
  settle.pass(autonomous(world).context)
  assert board.status(world, id) == "review"
  let assert #(200, _) = board.act(world, id, "accept", board.at(1))
  let world = autonomous(world)
  assert create(world, support.fresh("bad"), policy(name, 0, 100, 10)).0 == 422
  assert create(world, support.fresh("expired"), policy(name, 2, 100, 10)).0
    == 422
  assert create(
      world,
      support.fresh("none"),
      policy("company/absent", 2, 4_000_000_000, 10),
    ).0
    == 422
}

pub fn a_retry_of_a_legacy_prefixed_card_is_replayed_test() -> Nil {
  use world <- board.with_world
  let world = autonomous(world)
  let body = policy(reviewer(world), 2, 4_000_000_000, 500)
  let key = support.fresh("create")
  let id = "task-" <> shared.digest([world.team, people.local_user.id, key])
  let assert Ok(tasks.Applied) =
    tasks.create(
      tasks.postgres(world.database),
      board_id: "team/" <> world.team,
      task_id: id,
      title: "Legacy",
      body: body,
      acceptance: task_assignments.no_review,
      parents: [],
      assignee: Some("agent"),
    )
  let assert #(200, repeated) =
    board.post(world, board.board_path(world.team), key, [
      #("title", json.string("Legacy")),
      #("assignee", json.string("agent")),
      #("body", json.string(body)),
    ])
  assert board.text(repeated, ["task", "id"]) == id
  assert string.contains(repeated, "\"replayed\":true")
  let assert Ok(stored) =
    tasks.get(world.context.tasks, board_id: "team/" <> world.team, task_id: id)
  assert !stored.agent_review
  assert stored.acceptance == task_assignments.no_review
}

pub fn a_stored_card_with_the_prefix_but_without_the_flag_keeps_its_history_test() -> Nil {
  use world <- board.with_world
  let name = reviewer(world)
  let body = policy(name, 2, 4_000_000_000, 500)
  let id = support.fresh("legacy")
  let assert Ok(tasks.Applied) =
    tasks.create(
      tasks.postgres(world.database),
      board_id: "team/" <> world.team,
      task_id: id,
      title: "Legacy",
      body: body,
      acceptance: task_assignments.no_review,
      parents: [],
      assignee: Some("agent"),
    )
  let before = board.status(world, id)
  assert before == "ready" || before == "todo"
  let assert #(200, _) =
    board.post(
      world,
      board.board_path(world.team) <> "/" <> id <> "/edit",
      "edit",
      [
        #("title", json.string("Legacy")),
        #("body", json.string("Plain text")),
      ],
    )
  assert board.text(board.read(world, id), ["task", "body"]) == "Plain text"
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  let #(_worker, _prompt) = board.engine_takes(world, "Legacy")
  assert board.status(world, id) == "running"
}

pub fn a_team_card_cannot_carry_a_standing_change_test() -> Nil {
  use world <- board.with_world
  let world = autonomous(world)
  let body =
    policy(reviewer(world), 3, 4_000_000_000, 500)
    |> string.replace(
      "\"checks\":",
      "\"change\":{\"owner\":\"shop\",\"repo\":\"prices\",\"repository_id\":42,\"base\":\"main\",\"workflows\":[99]},\"checks\":",
    )
  let #(status, answer) = create(world, support.fresh("team"), body)
  assert status != 200
  assert string.contains(answer, "agent_review")
}

/// The agents still look at the result, and then a person accepts it.
pub fn under_a_limit_an_approved_result_waits_for_a_person_test() -> Nil {
  use world <- board.with_world
  let world = autonomous(world)
  let #(id, worker) = start(world, 2)
  board.complete(world, worker, result)
  settle.pass(world.context)
  let #(review, header) = take(world, id, 1)
  let assert Ok(person_autonomy.Unlimited) = {
    use tx <- storage.transaction(world.database, fn(failure) { failure })
    autonomy_ceiling.set(
      tx,
      board: "team/" <> world.team,
      task: None,
      level: person_autonomy.ReversibleOnly,
    )
  }
  answer(world, review, header <> approve)
  parallel(world)
  assert board.status(world, id) == "review"
  let assert #(200, _) = board.act(world, id, "accept", board.at(1))
  assert board.status(world, id) == "done"
}

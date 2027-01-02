import audit
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleam/time/calendar
import gleam/time/timestamp
import hub/agent_support
import hub/autonomy
import hub/company_people
import hub/context.{Context}
import hub/goal_support as goal
import hub/model_choice_test
import hub/openapi_broken as broken
import hub/outcome_cost
import hub/support
import hub/team_board/review as gates
import hub/team_board/settle
import hub/team_board/shared
import hub/team_board_support.{type World, World} as board
import identity
import people
import sessions
import skill_hub
import task_assignments
import task_models
import task_outcomes
import tasks
import usage

fn full(world: World) -> World {
  World(..world, context: Context(..world.context, autonomy: autonomy.Full))
}

fn agent(world: World) -> String {
  let name = support.fresh("gate")
  agent_support.publish(
    world.database,
    "company",
    name,
    1,
    "",
    "Check the revision.",
  )
  "company/" <> name
}

const head = "1234567890abcdef1234567890abcdef12345678"

const pin = "Change: acme/export#42@" <> head

fn change(verifier: String, reviewer: String) -> String {
  let config =
    json.object([
      #("work_class", json.string("change")),
      #("verifier", json.string(verifier)),
      #("reviewer", json.string(reviewer)),
      #("repo", json.string("acme/export")),
      #("pull", json.int(42)),
      #("head_sha", json.string(head)),
      #("checks", json.array(["totals"], json.string)),
      #("max_attempts", json.int(2)),
      #("deadline", json.int(4_000_000_000)),
      #("budget_micro", json.int(500)),
    ])
  "[agent-review]\n" <> json.to_string(config) <> "\nCheck the export."
}

fn create(world: World, body: String) -> #(Int, String) {
  board.post(world, board.board_path(world.team), support.fresh("create"), [
    #("title", json.string("Export patch")),
    #("assignee", json.string("agent")),
    #("body", json.string(body)),
  ])
}

pub fn one_agent_cannot_own_both_change_gates_test() -> Nil {
  use world <- board.with_world
  let world = full(world)
  let same = agent(world)
  assert create(world, change(same, same)).0 == 422
}

/// The verifier answers in another form, so a person takes the card over and
/// returns it: the next attempt needs the verifier again.
pub fn a_returned_change_card_needs_its_verifier_again_test() -> Nil {
  use world <- board.with_world
  let world = full(world)
  let body = change(agent(world), agent(world))
  let result = "Test result: passed\n" <> pin
  let id = submit(world, body, result)
  let #(verify, revision) = take(world, "Verify " <> id)
  approve(world, verify, revision <> "\n**Approve**")
  settle.pass(world.context)
  settle.pass(world.context)
  assert string.contains(board.read(world, id), "review_stop")
  let back = [#("note", json.string("Again")), ..board.at(1)]
  assert board.act(world, id, "send_back", back).0 == 200
  let assert #(200, _) = board.act(world, id, "start", board.at(1))
  let #(worker, _) = board.engine_takes(world, "Again")
  board.complete(world, worker, result)
  settle.pass(world.context)
  let #(verify, first) = take(world, "Verify " <> id)
  assert board.act(world, id, "accept", board.at(2)).0 == 409
  approve(world, verify, first)
  settle.pass(world.context)
  settle.pass(world.context)
  let #(review, second) = take(world, "Review " <> id)
  approve(world, review, second)
  settle.pass(world.context)
  assert board.status(world, id) == "done"
}

fn submit(world: World, body: String, result: String) -> String {
  let assert #(200, created) = create(world, body)
  let id = board.text(created, ["task", "id"])
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  let #(worker, prompt) = board.engine_takes(world, "Export patch")
  case string.contains(body, head) {
    True -> {
      assert string.contains(prompt, pin)
    }
    False -> Nil
  }
  board.complete(world, worker, result)
  settle.pass(world.context)
  id
}

fn take(world: World, marker: String) -> #(support.Turn, String) {
  let #(turn, prompt) = board.engine_takes(world, marker)
  let assert [_, revision, ..] = string.split(prompt, "\n")
  assert string.contains(revision, pin)
  #(turn, revision)
}

fn approve(world: World, turn: support.Turn, revision: String) -> Nil {
  let text = revision <> "\nApprove\nPASS totals\nFeedback: checked"
  board.complete(
    world,
    turn,
    json.to_string(json.object([#("text", json.string(text))])),
  )
}

pub fn change_needs_two_distinct_openings_after_restart_test() -> Nil {
  use world <- board.with_world
  let world = full(world)
  let body = change(agent(world), agent(world))
  let id = submit(world, body, "Test result: passed\n" <> pin)
  let #(verify, first) = take(world, "Verify " <> id)
  assert board.act(world, id, "accept", board.at(1)).0 == 409
  approve(world, verify, first)
  settle.pass(broken.accept_fails(world.context, sessions.TryAgain))
  assert board.status(world, id) == "review"
  let world =
    full(
      World(
        ..world,
        context: support.with_sandboxes(support.hub(world.database, None)),
      ),
    )
  settle.pass(world.context)
  settle.pass(world.context)
  assert board.status(world, id) == "review"
  let #(review, second) = take(world, "Review " <> id)
  assert verify.id != review.id
  assert first != second
  assert board.act(world, id, "accept", board.at(1)).0 == 409
  let scope = "team/" <> world.team
  let assert Ok(task) = tasks.get(world.context.tasks, scope, id)
  let assert Ok(state) = task_assignments.review(world.database, scope, task)
  let assert Some(#(a, _)) = state.verification
  let assert Some(#(b, _)) = state.opening
  assert a != b
  assert tasks.accept(world.context.tasks, scope, id, 1)
    == Error(tasks.NotAllowed)
  assert task_assignments.accept_review(
      world.context.tasks,
      scope,
      task,
      "other result",
      state,
    )
    == Error(tasks.NotAllowed)
  assert support.claim(world.context, support.fresh("extra")).0 == 204
  approve(world, review, second)
  settle.pass(world.context)
  assert board.status(world, id) == "done"
}

const submitted = "Test result: passed\n" <> pin

fn protected(world: World) -> String {
  submit(world, change(agent(world), agent(world)), submitted)
}

pub fn both_gates_keep_the_worker_model_when_the_board_changes_test() -> Nil {
  use world <- board.without_model
  let ctx = context.build(world.database, model_choice_test.settings(), None)
  let world = full(World(..world, context: support.with_sandboxes(ctx)))
  let scope = "team/" <> world.team
  let assert Ok(_) =
    task_models.configure(world.database, scope, Some("studio"), "initial")
  let assert #(200, created) = create(world, change(agent(world), agent(world)))
  let id = board.text(created, ["task", "id"])
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  let #(worker, _) = board.engine_takes(world, "Export patch")
  board.set_default(world)
  board.complete(world, worker, submitted)
  let gates =
    list.map(["Verify ", "Review "], fn(stage) {
      settle.pass(world.context)
      let #(turn, revision) = take(world, stage <> id)
      let assert #(200, claim) = support.claim(world.context, turn.claim_key)
      assert support.text_of(claim, "model") == "studio"
      approve(world, turn, revision)
      task_models.for_turn(world.database, turn.id)
    })
  settle.pass(world.context)
  assert board.status(world, id) == "done"
  assert gates == [Ok(Some(Some("studio"))), Ok(Some(Some("studio")))]
}

pub fn verifier_charges_reach_attempt_history_and_monthly_outcomes_test() -> Nil {
  use world <- board.with_world
  let world = full(world)
  let third = company_people.someone(world.database, "Third")
  company_people.lead(world.database, world.admin, world.team, third.id)
  let body = change(agent(world), agent(world))
  let provider =
    support.provider(process.new_subject(), support.model, fn() { Nil })
  let paying = Context(..world.context, provider: Some(provider))
  let costs =
    list.map([people.local_user, world.bo, third], fn(person) {
      let assert #(200, created) = create(world, body)
      let id = board.text(created, ["task", "id"])
      let assert #(200, _) =
        board.act_as(world, person, id, "start", board.at(0))
      let #(worker, _) = board.engine_takes(world, "Export patch")
      board.complete(world, worker, submitted)
      settle.pass(world.context)
      let #(verify, first) = take(world, "Verify " <> id)
      let assert #(200, _) =
        support.call(
          paying,
          verify,
          verify.token,
          "model-calls",
          "model-1",
          support.model_body(support.model),
        )
      approve(world, verify, first)
      settle.pass(world.context)
      let #(review, second) = take(world, "Review " <> id)
      approve(world, review, second)
      settle.pass(world.context)
      let detail = board.read(world, id)
      assert board.text(detail, ["task", "status"]) == "done"
      let cost = decode.at(["cost_micro"], decode.int)
      assert json.parse(detail, cost) == Ok(120)
      json.parse(detail, decode.at(["attempts"], decode.list(cost)))
    })
  let month =
    timestamp.from_unix_seconds(world.context.clock.now())
    |> timestamp.to_rfc3339(calendar.utc_offset)
    |> string.slice(0, 7)
  let scope = "team/" <> world.team
  let assert Ok(done) = task_outcomes.read(world.database, scope, month)
  let mean = outcome_cost.mean(world.context, scope, done)
  assert #(costs, mean) == #([Ok([120]), Ok([120]), Ok([120])], Ok(Some(120)))
}

fn stopped(world: World, id: String, reason: String) -> Nil {
  let shown = board.read(world, id)
  assert board.text(shown, ["task", "status"]) != "done"
  assert string.contains(board.text(shown, ["stop_reason"]), reason)
}

pub fn a_result_needs_only_the_configured_verifier_test() -> Nil {
  use world <- board.with_world
  let world = full(world)
  let body =
    "[agent-review]\n{\"work_class\":\"result\",\"verifier\":\""
    <> agent(world)
    <> "\",\"checks\":[\"totals\"],\"max_attempts\":1,\"deadline\":4000000000,\"budget_micro\":500}\nCheck the export."
  let id = submit(world, body, "Test result: passed")
  let #(turn, prompt) = board.engine_takes(world, "Verify " <> id)
  let assert [_, revision, ..] = string.split(prompt, "\n")
  assert board.status(world, id) == "review"
  approve(world, turn, revision)
  settle.pass(world.context)
  assert board.status(world, id) == "done"
}

pub fn invalid_or_ambiguous_policy_cannot_fall_back_to_single_review_test() -> Nil {
  use world <- board.with_world
  let world = full(world)
  let verifier = agent(world)
  let body = change(verifier, agent(world))
  use #(old, new) <- list.each([
    #("\"change\"", "\"other\""),
    #("\"change\"", "null"),
    #("\"change\"", "\"change\",\"work_class\":\"result\""),
    #("\"work_class\":\"change\",", ""),
    #("\"change\"", "\"result\""),
    #("verifier", "other"),
    #(verifier, "company/absent"),
    #("acme/export", "acme/../export"),
    #("\"pull\":42", "\"pull\":0"),
    #(head, "deadbeef"),
    #(head, string.repeat("g", 40)),
    #(head, string.repeat("0", 40)),
  ])
  assert create(world, string.replace(body, old, new)).0 == 422
}

pub fn worker_cannot_replace_or_omit_the_member_pin_test() -> Nil {
  use world <- board.with_world
  let world = full(world)
  let body = change(agent(world), agent(world))
  use text <- list.each([
    "Test result: passed",
    string.replace(submitted, "acme", "other"),
    string.replace(submitted, "#42", "#41"),
    string.replace(submitted, head, string.repeat("a", 40)),
    submitted <> "\n" <> pin,
  ])
  let id = submit(world, body, text)
  stopped(world, id, "pin")
  assert board.act(world, id, "accept", board.at(1)).0 == 409
}

pub fn the_verifier_must_report_every_check_on_the_exact_head_test() -> Nil {
  use world <- board.with_world
  let world = full(world)
  let id = protected(world)
  let #(verify, revision) = take(world, "Verify " <> id)
  approve(world, verify, string.replace(revision, head, string.repeat("c", 40)))
  settle.pass(world.context)
  stopped(world, id, "stale")
  let id = protected(world)
  let #(verify, revision) = take(world, "Verify " <> id)
  let reply = revision <> "\nApprove\nFeedback: checked"
  board.complete(
    world,
    verify,
    json.to_string(json.object([#("text", json.string(reply))])),
  )
  settle.pass(world.context)
  stopped(world, id, "missing")
}

pub fn a_verification_cannot_double_as_pre_merge_review_test() -> Nil {
  use world <- board.with_world
  let world = full(world)
  let id = protected(world)
  let #(verify, revision) = take(world, "Verify " <> id)
  approve(world, verify, revision)
  settle.pass(world.context)
  let #(review, _) = take(world, "Review " <> id)
  approve(world, review, revision)
  settle.pass(world.context)
  stopped(world, id, "stale")
}

pub fn the_worker_may_be_neither_of_the_named_agents_test() -> Nil {
  use world <- board.with_world
  let world = full(world)
  let verifier = agent(world)
  let reviewer = agent(world)
  use worker <- list.each([verifier, reviewer])
  let assert #(200, created) = create(world, change(verifier, reviewer))
  let id = board.text(created, ["task", "id"])
  let assert Ok(session) =
    world.context.conversations.open_team(
      people.local_user.id,
      world.team,
      shared.conversation_name(1, id),
      support.fresh("session"),
    )
  let assert "company/" <> name = worker
  let assert Ok(True) =
    skill_hub.choose_agent(world.database, session, "company", name)
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  let #(turn, _) = board.engine_takes(world, "Export patch")
  board.complete(world, turn, submitted)
  settle.pass(world.context)
  stopped(world, id, "itself")
}

fn switched_goal(
  world: World,
  worker: String,
  body: String,
  recover: Bool,
) -> String {
  let plan =
    json.object([
      #("mode", json.string("goal")),
      #("criterion", json.string("Export patch")),
      goal.command(),
    ])
  let assert #(200, created) =
    board.post(world, board.board_path(world.team), support.fresh("goal"), [
      #("title", json.string("Export patch")),
      #("assignee", json.string("agent")),
      #("body", json.string(body)),
      #("plan", plan),
    ])
  let id = board.text(created, ["task", "id"])
  let assert Ok(session) =
    world.context.conversations.open_team(
      people.local_user.id,
      world.team,
      shared.conversation_name(1, id),
      support.fresh("session"),
    )
  let assert "company/" <> name = worker
  let assert Ok(True) =
    skill_hub.choose_agent(world.database, session, "company", name)
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  let #(first, _) = goal.take(world, "Export patch")
  goal.finish(world, first, "Draft", goal.exited(1, "red"))
  let assert Ok(_) = skill_hub.replace_agent(world.database, session, None)
  goal.pass(world)
  let #(second, _) = goal.take(world, "Export patch")
  goal.finish(world, second, submitted, goal.exited(0, "green"))
  case recover {
    False -> Nil
    True -> {
      let scope = "team/" <> world.team
      let assert Ok(_) = tasks.heartbeat(world.context.tasks, scope, id, 1, 1)
      process.sleep(1100)
    }
  }
  goal.pass(world)
  assert goal.verdicts(world, id) == ["failed", "passed"]
  assert board.status(world, id) == "review"
  settle.pass(world.context)
  id
}

pub fn an_earlier_goal_worker_cannot_verify_after_an_agent_switch_test() -> Nil {
  use world <- board.with_world
  let world = full(world)
  let worker = agent(world)
  let id = switched_goal(world, worker, change(worker, agent(world)), False)
  stopped(world, id, "itself")
  assert support.claim(world.context, support.fresh("extra")).0 == 204
}

pub fn a_recovered_goal_cannot_use_an_earlier_worker_as_reviewer_test() -> Nil {
  use world <- board.with_world
  let world = full(world)
  let worker = agent(world)
  let id = switched_goal(world, worker, change(agent(world), worker), True)
  assert board.revision(world, id) == 2
  stopped(world, id, "itself")
  assert support.claim(world.context, support.fresh("extra")).0 == 204
}

pub fn distinct_agents_can_approve_a_goal_after_a_worker_switch_test() -> Nil {
  use world <- board.with_world
  let world = full(world)
  let id =
    switched_goal(
      world,
      agent(world),
      change(agent(world), agent(world)),
      False,
    )
  list.each(["Verify ", "Review "], fn(stage) {
    let #(turn, revision) = take(world, stage <> id)
    approve(world, turn, revision)
    settle.pass(world.context)
  })
  assert board.status(world, id) == "done"
}

fn stale_stop(world: World, stage: String) -> Nil {
  let assert #(200, created) = create(world, change(agent(world), agent(world)))
  let id = board.text(created, ["task", "id"])
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  let #(worker, _) = board.engine_takes(world, "Export patch")
  board.complete(world, worker, submitted)
  let team = shared.new(world.context, world.team, audit.Engine)
  let assert Ok(running) = shared.get(team, id)
  let assert Some(_) = settle.task(world.context, world.team, running)
  let assert Ok(task) = shared.get(team, id)
  case stage {
    "Review " -> {
      let assert Ok(Nil) = gates.step(team, task)
      let #(verify, revision) = take(world, "Verify " <> id)
      approve(world, verify, revision)
    }
    _ -> Nil
  }
  // Another hub commits the next opening after this pass reads the bindings.
  let clock =
    identity.clock(fn() {
      let assert Ok(Nil) = gates.step(team, task)
      4_000_000_000
    })
  let late = shared.Board(..team, context: Context(..world.context, clock:))
  let stale = gates.step(late, task)
  let #(gate, _) = take(world, stage <> id)
  assert stale == Error(shared.Refused(tasks.StaleClaim))
  let assert Ok(pending) = task_assignments.pending_reviews(world.database)
  assert list.contains(pending, #(shared.id(team), id))
  settle.pass(
    Context(..world.context, clock: identity.clock(fn() { 4_000_000_000 })),
  )
  assert sessions.read_turn(world.database, gate.id) == Ok(sessions.Stopping)
  stopped(world, id, "deadline")
  let assert Ok(after) = task_assignments.pending_reviews(world.database)
  assert !list.contains(after, #(shared.id(team), id))
  let assert #(200, _) =
    support.call(world.context, gate, gate.token, "stopped", "stopped", [])
  Nil
}

pub fn a_stop_cannot_miss_a_newly_bound_verifier_test() -> Nil {
  use world <- board.with_world
  stale_stop(full(world), "Verify ")
}

pub fn a_stop_cannot_miss_a_newly_bound_reviewer_test() -> Nil {
  use world <- board.with_world
  stale_stop(full(world), "Review ")
}

pub fn an_opening_without_its_configured_identity_cannot_approve_test() -> Nil {
  use world <- board.with_world
  let world = full(world)
  let id = protected(world)
  let scope = "team/" <> world.team
  let assert Ok(task) = tasks.get(world.context.tasks, scope, id)
  let assert Ok(state) = task_assignments.review(world.database, scope, task)
  let assert Some(#(session, _)) = state.verification
  let assert Ok(_) = skill_hub.replace_agent(world.database, session, None)
  let #(verify, revision) = take(world, "Verify " <> id)
  approve(world, verify, revision)
  settle.pass(world.context)
  stopped(world, id, "configured")
}

pub fn failed_review_restarts_both_gates_and_rejects_old_verification_test() -> Nil {
  use world <- board.with_world
  let world = full(world)
  let id = protected(world)
  let #(verify, revision) = take(world, "Verify " <> id)
  approve(world, verify, revision)
  settle.pass(world.context)
  let #(review, second) = take(world, "Review " <> id)
  let reply = second <> "\nApprove\nFAIL totals\nFeedback: incorrect tax"
  board.complete(
    world,
    review,
    json.to_string(json.object([#("text", json.string(reply))])),
  )
  settle.pass(world.context)
  let #(worker, prompt) = board.engine_takes(world, "incorrect tax")
  assert string.contains(prompt, pin)
  board.complete(world, worker, submitted)
  settle.pass(world.context)
  let #(next, current) = take(world, "Verify " <> id)
  assert current != revision
  assert next.id != verify.id
  approve(world, next, revision)
  settle.pass(world.context)
  stopped(world, id, "stale")
  assert board.revision(world, id) == 2
}

pub fn a_failed_verification_at_the_limit_never_opens_review_test() -> Nil {
  use world <- board.with_world
  let world = full(world)
  let body =
    string.replace(
      change(agent(world), agent(world)),
      "\"max_attempts\":2",
      "\"max_attempts\":1",
    )
  let id = submit(world, body, submitted)
  let #(verify, revision) = take(world, "Verify " <> id)
  let reply = revision <> "\nChanges\nFAIL totals\nFeedback: cannot verify"
  board.complete(
    world,
    verify,
    json.to_string(json.object([#("text", json.string(reply))])),
  )
  settle.pass(world.context)
  stopped(world, id, "attempt limit")
  assert board.act(world, id, "start", board.at(1)).0 == 409
  assert support.claim(world.context, support.fresh("extra")).0 == 204
}

pub fn cancellation_stops_verification_test() -> Nil {
  use world <- board.with_world
  let world = full(world)
  let id = protected(world)
  let #(turn, _) = take(world, "Verify " <> id)
  let assert #(200, _) = board.act(world, id, "cancel", [])
  assert sessions.read_turn(world.database, turn.id) == Ok(sessions.Stopping)
  let assert #(200, _) =
    support.call(world.context, turn, turn.token, "stopped", "stopped", [])
  settle.pass(world.context)
  assert board.status(world, id) == "cancelled"
}

pub fn both_gate_costs_and_deadline_apply_to_final_acceptance_test() -> Nil {
  use world <- board.with_world
  let world = full(world)
  use reason <- list.each(["budget", "deadline"])
  let id = protected(world)
  let #(verify, first) = take(world, "Verify " <> id)
  approve(world, verify, first)
  settle.pass(world.context)
  let #(review, second) = take(world, "Review " <> id)
  approve(world, review, second)
  let context = case reason {
    "budget" ->
      Context(..world.context, turn_costs: fn(ids) {
        Ok(
          list.map(ids, fn(id) {
            #(id, case id {
              _ if id == verify.id -> usage.TurnCost(0, 200)
              _ if id == review.id -> usage.TurnCost(275, 0)
              _ -> usage.TurnCost(25, 0)
            })
          }),
        )
      })
    _ -> Context(..world.context, clock: identity.clock(fn() { 4_000_000_000 }))
  }
  settle.pass(context)
  stopped(world, id, reason)
  case reason {
    "budget" -> {
      let detail = board.read(World(..world, context:), id)
      let cost = decode.at(["cost_micro"], decode.int)
      assert json.parse(detail, cost) == Ok(500)
      assert json.parse(detail, decode.at(["attempts"], decode.list(cost)))
        == Ok([500])
    }
    _ -> Nil
  }
}

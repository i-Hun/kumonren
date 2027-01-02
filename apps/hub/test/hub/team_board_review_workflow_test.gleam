import autonomy_ceiling
import gleam/dict
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/context.{Context}
import hub/support
import hub/team_board/settle
import hub/team_board/shared
import hub/team_board_review_test as fixture
import hub/team_board_support.{type World} as board
import identity
import people
import person_autonomy
import storage
import task_assignments
import tasks
import usage

pub fn missing_worker_evidence_and_missing_check_cannot_pass_test() -> Nil {
  use world <- board.with_world
  let world = fixture.autonomous(world)
  let #(id, worker) = fixture.start(world, 2)
  board.complete(world, worker, "Approve\nPASS totals\nPASS rounding")
  settle.pass(world.context)
  assert board.status(world, id) == "blocked"
  let #(id, worker) = fixture.start(world, 2)
  board.complete(world, worker, fixture.result)
  settle.pass(world.context)
  let #(review, header) = fixture.take(world, id, 1)
  fixture.answer(
    world,
    review,
    header <> "\nApprove\nPASS totals\nFeedback: ok",
  )
  settle.pass(world.context)
  let shown = board.read(world, id)
  assert board.text(shown, ["task", "status"]) != "done"
  assert string.contains(board.text(shown, ["stop_reason"]), "missing")
}

pub fn human_return_replays_only_against_its_own_revision_test() -> Nil {
  use world <- board.with_world
  let world = fixture.autonomous(world)
  let #(id, worker) = fixture.start(world, 2)
  board.complete(world, worker, fixture.result)
  assert board.status(world, id) == "review"
  let back = [#("note", json.string("Check refunds")), ..board.at(1)]
  let assert #(200, _) = board.act_as(world, world.bo, id, "send_back", back)
  fixture.parallel(world)
  let #(next, _) = board.engine_takes(world, "Check refunds")
  let assert #(200, _) = board.act_as(world, world.bo, id, "send_back", back)
  board.complete(world, next, "Test result: refund export")
  settle.pass(world.context)
  let #(review, header) = fixture.take(world, id, 2)
  fixture.answer(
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
  let shown = board.read(world, id)
  let steps = decode.list(decode.string)
  assert json.parse(shown, decode.at(["check", "by"], steps)) == Ok(["person"])
  assert json.parse(shown, decode.at(["check", "missing"], steps))
    == Ok(["person"])
  assert board.text(shown, ["check", "handoff", "note"])
    == "review: missing or invalid review evidence"
  assert board.text(shown, ["check", "handoff", "code"])
    == "review_invalid_evidence"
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
  let shown = board.read(world, id)
  assert board.text(shown, ["task", "status"]) == "ready"
  assert !string.contains(shown, "review_stop")
  let assert Ok(check) =
    json.parse(
      shown,
      decode.at(["check"], decode.dict(decode.string, decode.dynamic)),
    )
  assert !dict.has_key(check, "handoff")
}

pub fn a_returned_card_is_reviewed_by_the_agent_again_test() -> Nil {
  use #(world, id) <- stopped_by_the_reviewer
  let note = support.fresh("Review a new submission")
  let back = [#("note", json.string(note)), ..board.at(1)]
  assert board.act(world, id, "send_back", back).0 == 200
  let assert #(200, _) = board.act(world, id, "start", board.at(1))
  let #(next, _) = board.engine_takes(world, note)
  board.complete(world, next, "Test result: again")
  settle.pass(world.context)
  let #(review, header) = fixture.take(world, id, 2)
  assert board.act(world, id, "accept", board.at(2)).0 == 409
  fixture.answer(world, review, header <> fixture.approve)
  settle.pass(world.context)
  assert board.status(world, id) == "done"
}

fn stopped_by_the_reviewer(run: fn(#(World, String)) -> Nil) -> Nil {
  use world <- board.with_world
  let world = fixture.autonomous(world)
  let #(id, worker) = fixture.start(world, 3)
  board.complete(world, worker, fixture.result)
  settle.pass(world.context)
  let #(review, header) = fixture.take(world, id, 1)
  fixture.answer(world, review, header <> "\n**Approve**")
  settle.pass(world.context)
  settle.pass(world.context)
  assert board.status(world, id) == "review"
  assert string.contains(board.read(world, id), "review_stop")
  run(#(world, id))
}

pub fn repeated_failure_stops_before_the_attempt_limit_test() -> Nil {
  use world <- board.with_world
  let world = fixture.autonomous(world)
  let #(id, worker) = fixture.start(world, 5)
  board.complete(world, worker, fixture.result)
  settle.pass(world.context)
  let reject = fn(revision) {
    let #(turn, header) = fixture.take(world, id, revision)
    fixture.answer(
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
  let world = fixture.autonomous(world)
  use reason <- list.each(["budget", "deadline"])
  let #(id, worker) = fixture.start(world, 3)
  board.complete(world, worker, fixture.result)
  settle.pass(world.context)
  let #(review, header) = fixture.take(world, id, 1)
  fixture.answer(world, review, header <> fixture.approve)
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
  let shown = board.read(fixture.restart(world), id)
  assert string.contains(board.text(shown, ["stop_reason"]), reason)
  assert board.text(shown, ["task", "status"]) != "done"
  assert string.contains(shown, fixture.result)
}

pub fn a_human_return_stops_the_review_and_the_next_revision_can_pass_test() -> Nil {
  use world <- board.with_world
  let world = fixture.autonomous(world)
  let #(id, worker) = fixture.start(world, 2)
  board.complete(world, worker, fixture.result)
  settle.pass(world.context)
  let #(old, _) = fixture.take(world, id, 1)
  let back = [#("note", json.string("Include tax")), ..board.at(1)]
  let assert #(200, _) = board.act_as(world, world.bo, id, "send_back", back)
  let assert #(200, _) =
    support.call(world.context, old, old.token, "stopped", "stopped", [])
  fixture.parallel(world)
  let #(next, _) = board.engine_takes(world, "Include tax")
  board.complete(world, next, "Test result: included tax")
  fixture.parallel(world)
  let #(review, header) = fixture.take(world, id, 2)
  let assert #(200, _) = board.act_as(world, world.bo, id, "send_back", back)
  fixture.answer(world, review, header <> fixture.approve)
  fixture.parallel(world)
  assert board.status(world, id) == "done"
  assert board.revision(world, id) == 2
}

pub fn a_departed_starter_cannot_launch_a_reviewer_test() -> Nil {
  use world <- board.with_world
  let world = fixture.autonomous(world)
  let body = fixture.policy(fixture.reviewer(world), 2, 4_000_000_000, 500)
  let assert #(200, created) = fixture.create(world, "Refund report", body)
  let id = board.text(created, ["task", "id"])
  let assert #(200, _) = board.act_as(world, world.bo, id, "start", board.at(0))
  let #(worker, _) = board.engine_takes(world, "Refund report")
  board.complete(world, worker, fixture.result)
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
  let world = fixture.autonomous(world)
  let #(id, worker) = fixture.start(world, 3)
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
  let name = fixture.reviewer(world)
  let body = fixture.policy(name, 2, 4_000_000_000, 500)
  assert fixture.create(world, support.fresh("read"), body).0 == 422
  let id = board.added(world, "Ordinary", "agent")
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  let #(worker, _) = board.engine_takes(world, "Ordinary")
  board.complete(world, worker, body <> "\n" <> fixture.result)
  settle.pass(fixture.autonomous(world).context)
  assert board.status(world, id) == "review"
  let assert #(200, _) = board.act(world, id, "accept", board.at(1))
  let world = fixture.autonomous(world)
  assert fixture.create(
      world,
      support.fresh("bad"),
      fixture.policy(name, 0, 100, 10),
    ).0
    == 422
  assert fixture.create(
      world,
      support.fresh("expired"),
      fixture.policy(name, 2, 100, 10),
    ).0
    == 422
  assert fixture.create(
      world,
      support.fresh("none"),
      fixture.policy("company/absent", 2, 4_000_000_000, 10),
    ).0
    == 422
}

pub fn a_retry_of_a_legacy_prefixed_card_is_replayed_test() -> Nil {
  use world <- board.with_world
  let world = fixture.autonomous(world)
  let body = fixture.policy(fixture.reviewer(world), 2, 4_000_000_000, 500)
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
  let name = fixture.reviewer(world)
  let body = fixture.policy(name, 2, 4_000_000_000, 500)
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
  let world = fixture.autonomous(world)
  let body =
    fixture.policy(fixture.reviewer(world), 3, 4_000_000_000, 500)
    |> string.replace(
      "\"checks\":",
      "\"change\":{\"owner\":\"shop\",\"repo\":\"prices\",\"repository_id\":42,\"base\":\"main\",\"workflows\":[99]},\"checks\":",
    )
  let #(status, answer) = fixture.create(world, support.fresh("team"), body)
  assert status != 200
  assert string.contains(answer, "agent_review")
}

/// The agents still look at the result, and then a person accepts it.
pub fn under_a_limit_an_approved_result_waits_for_a_person_test() -> Nil {
  use world <- board.with_world
  let world = fixture.autonomous(world)
  let #(id, worker) = fixture.start(world, 2)
  board.complete(world, worker, fixture.result)
  settle.pass(world.context)
  let #(review, header) = fixture.take(world, id, 1)
  let assert Ok(person_autonomy.Unlimited) = {
    use tx <- storage.transaction(world.database, fn(failure) { failure })
    autonomy_ceiling.set(
      tx,
      board: "team/" <> world.team,
      task: None,
      level: person_autonomy.ReversibleOnly,
    )
  }
  fixture.answer(world, review, header <> fixture.approve)
  fixture.parallel(world)
  assert board.status(world, id) == "review"
  let assert #(200, _) = board.act(world, id, "accept", board.at(1))
  assert board.status(world, id) == "done"
}

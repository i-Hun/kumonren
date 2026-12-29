//// Real claims, conversations and the charge journal. Only the report clock
//// advances: a task created now belongs to a closed month for the reader.

import gleam/http.{Get}
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleam/time/calendar
import gleam/time/timestamp
import hub/api_session_support as session
import hub/company_people
import hub/context.{type Context, Context}
import hub/message_intake
import hub/openapi
import hub/support
import hub/team_board/shared
import identity
import sessions
import task_assignments
import task_goals
import tasks
import usage

type Board {
  Board(hub: Context, team: String, browser: session.Browser, month: String)
}

fn with_board(run: fn(Board, String, String, String) -> Nil) -> Nil {
  use db <- support.with_database
  let #(context, browser, admin) =
    session.company(support.hub(db, None), "Admin")
  use <- company_people.appointed(db, admin)
  let a = company_people.someone(db, "Same name").id
  let b = company_people.someone(db, "Same name").id
  let c = company_people.someone(db, "Another").id
  let team = company_people.team_of(db, admin, a)
  company_people.lead(db, admin, team, b)
  company_people.lead(db, admin, team, c)
  let now = context.clock.now()
  let month =
    timestamp.from_unix_seconds(now)
    |> timestamp.to_rfc3339(calendar.utc_offset)
    |> string.slice(0, 7)
  let hub =
    Context(..context, clock: identity.clock(fn() { now + 100 * 86_400 }))
  run(Board(hub, team, browser, month), a, b, c)
}

fn read(board: Board, report: String, baseline: String) -> openapi.Value {
  let path = "/api/v1/spend/outcomes"
  let url =
    path
    <> "?report="
    <> report
    <> "&team="
    <> board.team
    <> "&baseline="
    <> baseline
  let assert #(200, body) =
    openapi.call(
      board.hub,
      openapi.documented(Get, path),
      session.ask(board.browser, Get, url),
    )
  openapi.parse(body)
}

fn report(board: Board) -> openapi.Value {
  openapi.at(read(board, board.month, "2023-12"), ["report"])
}

fn card(board: Board, review: Bool) -> String {
  let id = support.fresh("task")
  let acceptance = case review {
    True -> task_assignments.needs_review
    False -> task_assignments.no_review
  }
  let assert Ok(tasks.Applied) =
    tasks.create(
      board.hub.tasks,
      board_id: "team/" <> board.team,
      task_id: id,
      title: "private",
      body: "",
      acceptance:,
      parents: [],
      assignee: None,
    )
  id
}

fn finish(board: Board, id: String, worker: String) -> Int {
  let store = board.hub.tasks
  let scope = "team/" <> board.team
  let assert Ok(lease) =
    tasks.claim(
      store,
      board_id: scope,
      task_id: id,
      worker_id: worker,
      claim_key: support.fresh("claim"),
      ttl_seconds: 60,
      assignee: None,
    )
  let assert Ok(tasks.Applied) =
    tasks.finish(
      store,
      board_id: scope,
      task_id: id,
      claim_no: lease.claim_no,
      result: Some("private result"),
    )
  lease.claim_no
}

fn accept(board: Board, id: String, person: String) -> Nil {
  let claim_no = finish(board, id, "agent/" <> person)
  let assert Ok(tasks.Applied) =
    tasks.accept(
      board.hub.tasks,
      board_id: "team/" <> board.team,
      task_id: id,
      claim_no:,
    )
  Nil
}

fn charge(board: Board, turn: String, micro: Int) -> Nil {
  let store = usage.postgres(board.hub.database)
  let request = support.fresh("request")
  let assert Ok(usage.Done) =
    usage.reserve(
      store,
      request_id: request,
      turn_id: turn,
      account: board.hub.account,
      period: board.hub.period,
      route: "chat",
      request_digest: "sha256:" <> request,
      price_version: "test",
      maximum_micro: 900_000,
      turn_limit_micro: 10_000_000,
      turn_request_limit: 100,
      shares: ["team/" <> board.team],
    )
  let assert Ok(Nil) = usage.mark_sent(store, request_id: request)
  let assert Ok(usage.Done) =
    usage.settle(
      store,
      request_id: request,
      model_actual: "model",
      input_tokens: 10,
      output_tokens: 20,
      cached_input_tokens: 0,
      cache_write_tokens: 0,
      cost_micro: micro,
    )
  Nil
}

fn turn(board: Board, session_id: String, key: String, cost: Int) -> String {
  let hub = board.hub
  let assert Ok(receipt) =
    hub.accept_with_choice(
      session_id,
      key,
      "work",
      sessions.per_turn_sandbox,
      message_intake.Automation(message_intake.Operator),
    )
  let assert Ok(entries) = sessions.read_session(hub.turns, session_id:)
  let assert Ok(entry) =
    list.find(entries, fn(e) { e.sequence == receipt.sequence })
  let assert Some(turn) = entry.turn
  charge(board, turn.turn_id, cost)
  let assert Ok(_) =
    sessions.stop_turn(hub.turns, session_id:, turn_id: turn.turn_id)
  turn.turn_id
}

fn run(
  board: Board,
  id: String,
  person: String,
  claim: Int,
  cost: Int,
) -> #(String, String) {
  let name = shared.conversation_name(claim, id)
  let assert Ok(session_id) =
    board.hub.conversations.open_team(
      person,
      board.team,
      name,
      support.fresh("session"),
    )
  #(session_id, turn(board, session_id, name, cost))
}

pub fn independent_people_not_claims_tasks_or_display_names_test() -> Nil {
  use board, a, b, c <- with_board
  let task = card(board, True)
  let scope = "team/" <> board.team
  let assert Ok(_) =
    tasks.claim(
      board.hub.tasks,
      board_id: scope,
      task_id: task,
      worker_id: "agent/" <> a,
      claim_key: support.fresh("claim"),
      ttl_seconds: 60,
      assignee: None,
    )
  let assert Ok(_) =
    tasks.release(board.hub.tasks, board_id: scope, task_id: task, claim_no: 1)
  accept(board, task, a <> "/1")
  let _ = run(board, task, a, 1, 10_000)
  list.each([a, b], fn(person) {
    let id = card(board, True)
    accept(board, id, person)
    let _ = run(board, id, person, 1, 10_000)
    Nil
  })
  list.each([a, b, b], fn(person) {
    let _ = finish(board, card(board, False), "person/" <> person)
    Nil
  })
  // Imported or program principals cannot turn two people into three.
  let _ = finish(board, card(board, False), "person/import")
  let _ = finish(board, card(board, False), "agent/service-test")
  let hidden = report(board)
  assert openapi.at(hidden, ["agent_done"]) == openapi.Null
  assert openapi.at(hidden, ["human"]) == openapi.Null
  assert openapi.at(hidden, ["accepted"]) == openapi.Null
  let _ = finish(board, card(board, False), "agent/" <> c)
  let shown = report(board)
  assert openapi.at(shown, ["agent_done"]) == openapi.Integer(4)
  assert openapi.at(shown, ["accepted"]) == openapi.Null
  let last = card(board, True)
  accept(board, last, c)
  let accepted = openapi.at(report(board), ["accepted"])
  assert openapi.at(accepted, ["count"]) == openapi.Integer(4)
  assert openapi.at(accepted, ["mean_cost_micro"]) == openapi.Null
  let _ = run(board, last, c, 1, 50_000)
  assert openapi.at(report(board), ["accepted", "mean_cost_micro"])
    == openapi.Integer(20_000)
}

pub fn retries_goal_cycles_and_judges_but_not_other_team_spend_test() -> Nil {
  use board, a, b, c <- with_board
  let id = card(board, True)
  list.each([1, 2], fn(n) {
    assert finish(board, id, "agent/" <> a) == n
    let _ = run(board, id, a, n, 25_000)
    let assert Ok(_) =
      tasks.send_back(
        board.hub.tasks,
        board_id: "team/" <> board.team,
        task_id: id,
        claim_no: n,
        note: Some("private"),
      )
    Nil
  })
  accept(board, id, a)
  let #(session_id, first) = run(board, id, a, 3, 50_000)
  let goals = shared.goals(board.hub)
  let key = task_goals.Key(id, 3, 1)
  let assert Ok(_) = task_goals.open_cycle(goals, key, session_id)
  let assert Ok(_) = task_goals.sent(goals, key, 1, replaces: None)
  let assert Ok(_) =
    task_goals.judge(
      goals,
      key,
      task_goals.Judged(
        first,
        task_goals.Failed,
        "gaps",
        "digest",
        None,
        900_000,
      ),
    )
  charge(board, "judge-" <> first, 20_000)
  let next = task_goals.Key(id, 3, 2)
  let assert Ok(_) = task_goals.open_cycle(goals, next, session_id)
  let _ =
    turn(board, session_id, shared.conversation_name(3, id) <> "-2", 80_000)
  let assert Ok(_) = task_goals.sent(goals, next, 2, replaces: None)
  let _ = turn(board, session_id, "not-a-cycle", 750_000)
  charge(board, support.fresh("unrelated"), 750_000)
  list.each([a, b, c], fn(person) {
    let another = card(board, True)
    accept(board, another, person)
    let _ = run(board, another, person, 1, 100_000)
    Nil
  })
  let automatic = card(board, False)
  let _ = finish(board, automatic, "agent/" <> c)
  let _ = run(board, automatic, c, 1, 700_000)
  let shown = report(board)
  assert openapi.at(shown, ["agent_done"]) == openapi.Integer(5)
  assert openapi.at(shown, ["human"]) == openapi.Null
  let accepted = openapi.at(shown, ["accepted"])
  assert openapi.at(accepted, ["count"]) == openapi.Integer(4)
  assert openapi.at(accepted, ["first_pass_share"]) == openapi.Number(0.75)
  assert openapi.at(accepted, ["send_backs"]) == openapi.Integer(2)
  assert openapi.at(accepted, ["mean_cost_micro"]) == openapi.Integer(125_000)
}

pub fn a_pre_adoption_month_needs_no_agent_test() -> Nil {
  use board, a, b, c <- with_board
  list.each([a, b, c], fn(person) {
    let _ = finish(board, card(board, False), "person/" <> person)
    Nil
  })
  let later =
    timestamp.from_unix_seconds(board.hub.clock.now() - 40 * 86_400)
    |> timestamp.to_rfc3339(calendar.utc_offset)
    |> string.slice(0, 7)
  let result = read(board, later, board.month)
  let baseline = openapi.at(result, ["baseline"])
  assert openapi.at(baseline, ["agent_done"]) == openapi.Null
  assert openapi.at(baseline, ["accepted"]) == openapi.Null
  assert openapi.at(baseline, ["human", "count"]) == openapi.Integer(3)
  assert openapi.at(result, ["report", "human"]) == openapi.Null
}

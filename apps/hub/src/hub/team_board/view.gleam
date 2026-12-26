//// How the board of a team and one of its tasks look in an answer of the API.
//// The private draft of a turn is in none of them.

import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/conversation_activity.{type Ask}
import hub/task_json
import hub/team_board/cycles
import hub/team_board/shared.{type Board, type Problem, Agent, Person}
import sessions
import task_assignments
import task_goals
import tasks

fn fields(task: tasks.Task) -> List(#(String, Json)) {
  [
    #("id", json.string(task.task_id)),
    #("title", json.string(task.title)),
    #("status", json.string(task_json.status(task.status))),
    #("assignee", json.nullable(task.assignee, json.string)),
    #("assignment", json.int(task.assignment_no)),
    #("revision", json.int(task.claim_no)),
    #("waits_for", json.array(task.parents, json.string)),
    #("block", json.nullable(task.block, block)),
  ]
}

fn block(block: tasks.Block) -> Json {
  let reason = case block.reason {
    tasks.NeedsInput -> "needs_input"
    tasks.NoAccess -> "no_access"
    tasks.Transient -> "transient"
  }
  json.object([
    #("reason", json.string(reason)),
    #("note", json.string(block.note)),
  ])
}

pub fn full(task: tasks.Task) -> Json {
  json.object(list.append(fields(task), [#("body", json.string(task.body))]))
}

/// `asks` is what the agent of the task waits for its person with.
pub fn listed(task: tasks.Task, asks: Option(Ask)) -> Json {
  json.object(list.append(fields(task), waits_fields(asks)))
}

/// The same with the body, for the read of one task.
pub fn shown(task: tasks.Task, asks: Option(Ask)) -> Json {
  let body = #("body", json.string(task.body))
  json.object(list.append(fields(task), [body, ..waits_fields(asks)]))
}

fn waits_fields(asks: Option(Ask)) -> List(#(String, Json)) {
  let kind =
    option.map(asks, fn(ask) {
      case ask {
        conversation_activity.AsksApproval -> "approval"
        conversation_activity.AsksQuestion -> "question"
      }
    })
  [
    #("waits_for_person", json.bool(option.is_some(asks))),
    #("asks", json.nullable(kind, json.string)),
  ]
}

pub fn attempt(attempt: task_assignments.Attempted) -> Json {
  let who = case shared.worker(attempt) {
    Agent(..) -> shared.agent
    Person(id:) -> id
  }
  json.object([
    #("revision", json.int(attempt.claim_no)),
    #("who", json.string(who)),
    #("result", json.nullable(attempt.result, json.string)),
    #("note", json.nullable(attempt.note, json.string)),
    #("answer", json.nullable(attempt.answer, answer)),
  ])
}

fn answer(answer: task_assignments.Answer) -> Json {
  json.string(case answer {
    task_assignments.Accepted -> "accepted"
    task_assignments.SentBack -> "sent_back"
    task_assignments.Unblocked -> "unblocked"
  })
}

/// The turn of the latest run of the agent, if it has one.
pub fn run(found: Option(#(String, String, sessions.Turn))) -> Json {
  json.nullable(found, fn(found) {
    let #(started_by, conversation, turn) = found
    json.object([
      #("conversation", json.string(conversation)),
      #("turn_id", json.string(turn.turn_id)),
      #("state", json.string(state(turn.state))),
      #("started_by", json.string(started_by)),
    ])
  })
}

fn state(state: sessions.State) -> String {
  case state {
    sessions.Running -> "running"
    sessions.Waiting -> "waiting"
    sessions.Stopping -> "stopping"
    sessions.Stopped -> "stopped"
    sessions.Done(..) -> "done"
    sessions.Failed(..) -> "failed"
  }
}

/// How the card runs, what its cycles gave and what they cost, and why its goal
/// stopped.
pub fn goal(
  board: Board,
  task: tasks.Task,
) -> Result(List(#(String, Json)), Problem) {
  let goals = shared.goals(board.context)
  use plan <- result.try(
    task_goals.plan(goals, task.task_id) |> shared.refusable,
  )
  use found <- result.try(
    task_goals.cycles(goals, task.task_id) |> shared.refusable,
  )
  use costed <- result.map(
    list.try_map(found, fn(cycle) {
      use cost <- result.map(cycles.cost(board.context, cycle))
      #(cycle, cost)
    }),
  )
  let total = list.fold(costed, 0, fn(sum, pair) { int.add(sum, pair.1) })
  let stop = case task.block {
    Some(tasks.Block(note:, ..)) ->
      case string.starts_with(note, "goal:") {
        True -> Some(note)
        False -> None
      }
    None -> None
  }
  [
    #("plan", plan_json(plan)),
    #("cycles", json.array(costed, cycle_json)),
    #("cost_micro", json.int(total)),
    #("stop_reason", json.nullable(stop, json.string)),
  ]
}

fn plan_json(plan: task_goals.Plan) -> Json {
  let #(mode, criterion, command, max_cycles, budget, deadline) = case
    plan.goal
  {
    None -> #("classic", None, None, None, None, None)
    Some(goal) -> #(
      "goal",
      Some(goal.criterion),
      case goal.check {
        task_goals.Command(command) -> Some(command)
        task_goals.Judge -> None
      },
      Some(goal.max_cycles),
      goal.budget_micro,
      goal.deadline,
    )
  }
  json.object([
    #("mode", json.string(mode)),
    #("criterion", json.nullable(criterion, json.string)),
    #("check_command", json.nullable(command, json.string)),
    #("max_cycles", json.nullable(max_cycles, json.int)),
    #("budget_micro", json.nullable(budget, json.int)),
    #("deadline", json.nullable(deadline, json.int)),
    #(
      "start_at",
      json.nullable(option.map(plan.start, fn(start) { start.at }), json.int),
    ),
    #("start_note", json.nullable(plan.note, json.string)),
  ])
}

fn cycle_json(pair: #(task_goals.Cycle, Int)) -> Json {
  let #(cycle, cost) = pair
  let judged = cycle.judged
  let command = option.then(judged, fn(judged) { judged.command })
  json.object([
    #("revision", json.int(cycle.key.claim_no)),
    #("cycle", json.int(cycle.key.cycle_no)),
    #(
      "turn_id",
      json.nullable(
        option.map(judged, fn(judged) { judged.turn_id }),
        json.string,
      ),
    ),
    #(
      "verdict",
      json.nullable(
        option.map(judged, fn(judged) {
          task_goals.verdict_name(judged.verdict)
        }),
        json.string,
      ),
    ),
    #(
      "gaps",
      json.nullable(option.map(judged, fn(judged) { judged.gaps }), json.string),
    ),
    #(
      "exit_code",
      json.nullable(
        option.map(command, fn(command) { command.exit_code }),
        json.int,
      ),
    ),
    #(
      "output",
      json.nullable(
        option.map(command, fn(command) { command.output }),
        json.string,
      ),
    ),
    #("cost_micro", json.int(cost)),
  ])
}

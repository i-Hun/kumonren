//// How the board of a team and one of its tasks look in an answer of the API.
//// The private draft of a turn is in none of them.

import gleam/bool
import gleam/dict
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/attempt_history
import hub/card_history
import hub/conversation_activity.{type Ask}
import hub/conversation_rule
import hub/task_json
import hub/task_thread_api
import hub/team_board/card_check
import hub/team_board/cycles
import hub/team_board/delegation_view
import hub/team_board/money_notice
import hub/team_board/review_notice
import hub/team_board/review_policy
import hub/team_board/runs
import hub/team_board/shared.{type Board, type Problem, Agent, Person}
import sessions
import task_assignments
import task_comments
import task_goals
import task_priority
import tasks

fn fields(task: tasks.Task) -> List(#(String, Json)) {
  [
    #("id", json.string(task.task_id)),
    #("title", json.string(task.title)),
    #("status", json.string(task_json.status(task.status))),
    #("assignee", json.nullable(task.assignee, json.string)),
    #("assignment", json.int(task.assignment_no)),
    #(
      "review_required",
      json.bool(task.acceptance == task_assignments.needs_review),
    ),
    #("revision", json.int(task.claim_no)),
    #("comment_count", json.int(task.comment_count)),
    #("priority", json.string(task_priority.to_text(task.priority))),
    #("waits_for", json.array(task.parents, json.string)),
    #("block", json.nullable(task.block, block)),
    ..task_json.model_fields(task)
  ]
}

fn public_note(note: String) -> String {
  case note {
    "goal: the judge failed: " as prefix <> reason ->
      prefix <> task_json.public_failure(reason)
    _ -> task_json.public_failure(note)
  }
}

fn block(block: tasks.Block) -> Json {
  let reason = case block.reason {
    tasks.NeedsInput -> "needs_input"
    tasks.NoAccess -> "no_access"
    tasks.Transient -> "transient"
  }
  json.object([
    #("reason", json.string(reason)),
    #("note", json.string(public_note(block.note))),
    #("code", json.nullable(block.code, json.string)),
  ])
}

pub fn full(task: tasks.Task) -> Json {
  json.object(list.append(fields(task), [#("body", json.string(task.body))]))
}

fn personal(task: tasks.Task) -> List(#(String, Json)) {
  [
    #("parts", json.array(task.parents, json.string)),
    #("lease_expired", json.bool(task.lease_expired)),
    ..fields(task)
  ]
}

pub fn changed(board: Board, task: tasks.Task) -> Json {
  case board.owner {
    None -> full(task)
    Some(_) ->
      json.object([#("body", json.string(task.body)), ..personal(task)])
  }
}

/// A list carries every body: the page searches the text of all cards.
pub fn listed(board: Board, task: tasks.Task, asks: Option(Ask)) -> Json {
  let card = case board.owner {
    None -> fields(task)
    Some(_) -> personal(task)
  }
  let body = #("body", json.string(task.body))
  json.object(list.append(waits_fields(asks), [body, ..card]))
}

/// Count the comments in this response, including any that arrived after
/// the board read the task.
pub fn detail(
  board: Board,
  task: tasks.Task,
  person: String,
  asks: Option(Ask),
) -> Result(List(#(String, Json)), Problem) {
  let task_id = task.task_id
  use attempts <- result.try(shared.attempts(board, task_id))
  use latest <- result.try(case shared.latest_run(attempts) {
    None -> Ok(None)
    Some(#(starter, origin)) -> {
      use found <- result.map(runs.turn(board, starter, origin, task_id))
      option.map(found, fn(found) {
        #(starter, shared.conversation_name(origin, task_id), found.1)
      })
    }
  })
  use review <- result.try(review_policy.shown(board, task))
  let turn = option.map(latest, fn(latest) { latest.2 })
  use money <- result.try(money_notice.field(board, task, turn, review))
  let attempts = review_notice.appended(attempts, review, task.claim_no)
  use history <- result.try(history(board, task, attempts, review))
  use #(comments, count) <- result.try(
    task_thread_api.comments(board.context, shared.id(board), task_id, person)
    |> shared.refusable,
  )
  use delegated <- result.try(delegation_view.of(board, task_id, person))
  let task = tasks.Task(..task, comment_count: count)
  use log <- result.try(card_history.read(board, task_id, attempts))
  use rule <- result.map(rule(board, task_id))
  [
    #("task", shown(board, task, asks)),
    #("comments", comments),
    #("can_edit", json.bool(task_comments.can_edit(task))),
    #("run", run(latest)),
    #("delegation", delegated),
    #("history", log),
    ..list.flatten([money, rule, history])
  ]
}

/// On a personal board, the rule of the conversation that holds for the card,
/// or null where it follows the settings of the person.
fn rule(
  board: Board,
  task_id: String,
) -> Result(List(#(String, Json)), Problem) {
  use <- bool.guard(board.owner == None, Ok([]))
  conversation_rule.of_card(board.context.database, shared.id(board), task_id)
  |> result.map(fn(held) {
    [#("rule", json.nullable(held, conversation_rule.to_json))]
  })
  |> result.try_recover(fn(_) { shared.refusable(Error(tasks.TryAgain)) })
}

fn shown(board: Board, task: tasks.Task, asks: Option(Ask)) -> Json {
  let card = case board.owner {
    None -> fields(task)
    Some(_) -> personal(task)
  }
  json.object([
    #("body", json.string(task.body)),
    ..list.append(waits_fields(asks), card)
  ])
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

fn attempt(
  attempt: task_assignments.Attempted,
  cost: Option(Int),
  files: Option(Json),
  stop: List(#(String, Json)),
) -> Json {
  let who = case shared.worker(attempt) {
    Agent(..) | Person("session/" <> _) -> shared.agent
    Person(id:) -> id
  }
  let extra = list.append(stop, attempt_history.fields(attempt, cost))
  let extra = case files {
    None -> extra
    Some(files) -> [#("files", files), ..extra]
  }
  json.object([
    #("who", json.string(who)),
    #("result", json.nullable(attempt.result, json.string)),
    #("note", json.nullable(attempt.note, json.string)),
    #("note_code", json.nullable(attempt.note_code, json.string)),
    #("answer", json.nullable(attempt.answer, answer)),
    ..extra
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
fn run(found: Option(#(String, String, sessions.Turn))) -> Json {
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

/// Share the cost of each cycle between the goal and its attempt.
fn history(
  board: Board,
  task: tasks.Task,
  attempts: List(task_assignments.Attempted),
  review: Option(task_assignments.Review),
) -> Result(List(#(String, Json)), Problem) {
  let goals = shared.goals(board.context)
  use plan <- result.try(
    task_goals.plan(goals, task.task_id) |> shared.refusable,
  )
  use found <- result.try(
    task_goals.cycles(goals, task.task_id) |> shared.refusable,
  )
  use costed <- result.try(
    list.try_map(found, fn(cycle) {
      use #(cost, turn) <- result.map(cycles.cost(board.context, cycle))
      #(cycle, cost, turn)
    }),
  )
  use costs <- result.try(
    attempt_history.costs(board, task.task_id, attempts, costed)
    |> shared.refusable,
  )
  use files <- result.try(
    attempt_history.result_files(board, task.task_id, attempts)
    |> shared.refusable,
  )
  use total <- result.map(case review {
    Some(review) -> review_policy.cost(board.context, review)
    None -> Ok(list.fold(costed, 0, fn(sum, pair) { int.add(sum, pair.1) }))
  })
  let stop = case task.block {
    Some(tasks.Block(note:, ..)) ->
      case string.starts_with(note, "goal:") || review != None {
        True -> Some(public_note(note))
        False -> None
      }
    None ->
      case review {
        None -> None
        Some(task_assignments.Review(stopped: Some(reason), ..)) -> Some(reason)
        Some(task_assignments.Review(stopped: None, ..)) ->
          list.last(attempts)
          |> option.from_result
          |> option.then(review_policy.retry_note(board.context, task, _))
      }
  }
  [
    #(
      "attempts",
      json.array(attempts, fn(row) {
        attempt(
          row,
          dict.get(costs, row.claim_no) |> option.from_result,
          dict.get(files, row.claim_no) |> option.from_result,
          review_notice.field(review, row.claim_no, task.claim_no),
        )
      }),
    ),
    #("check", card_check.shown(board, task, plan, found, review)),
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

fn cycle_json(pair: #(task_goals.Cycle, Int, Option(String))) -> Json {
  let #(cycle, cost, _) = pair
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
      json.nullable(
        option.map(judged, fn(judged) {
          case judged.verdict {
            task_goals.JudgeFailed -> task_json.public_failure(judged.gaps)
            task_goals.Passed
            | task_goals.Failed
            | task_goals.Unreadable
            | task_goals.CheckMissing -> judged.gaps
          }
        }),
        json.string,
      ),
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

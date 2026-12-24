//// How the board of a team and one of its tasks look in an answer of the API.
//// The private draft of a turn is in none of them.

import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option}
import hub/task_json
import hub/team_board/shared.{Agent, Person}
import sessions
import task_assignments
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

pub fn listed(task: tasks.Task) -> Json {
  json.object(fields(task))
}

pub fn full(task: tasks.Task) -> Json {
  json.object(list.append(fields(task), [#("body", json.string(task.body))]))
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

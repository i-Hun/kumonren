//// How a task looks in an answer of the API.

import gleam/dict.{type Dict}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import task_assignments
import task_comments
import task_priority
import tasks

/// How much of a task a view carries.
pub type Detail {
  WithBody
  WithoutBody
}

/// A closed task in a list is only a line.
pub fn listed(task: tasks.Task) -> Json {
  let closed = task.status == tasks.Done || task.status == tasks.Cancelled
  view(task, case closed {
    True -> WithoutBody
    False -> WithBody
  })
}

pub fn model_fields(task: tasks.Task) -> List(#(String, Json)) {
  [
    #("model", json.nullable(task.model, json.string)),
    #("model_source", json.nullable(task.model_source, json.string)),
  ]
}

pub fn comment(comment: task_comments.Comment) -> Json {
  json.object([
    #("kind", json.string(comment.kind)),
    #("author", json.string(comment.author)),
    #("text", json.string(comment.text)),
  ])
}

pub fn attempt(
  row: task_assignments.Attempted,
  files: Dict(Int, Json),
) -> Json {
  let answer = fn(decision) {
    json.string(case decision {
      task_assignments.Accepted -> "accepted"
      task_assignments.SentBack -> "sent_back"
      task_assignments.Unblocked -> "unblocked"
    })
  }
  let attached = case dict.get(files, row.claim_no) {
    Ok(found) -> [#("files", found)]
    Error(Nil) -> []
  }
  json.object([
    #("revision", json.int(row.claim_no)),
    #("model", json.nullable(row.model, json.string)),
    #("result", json.nullable(row.result, json.string)),
    #("note", json.nullable(row.note, json.string)),
    #("note_code", json.nullable(row.note_code, json.string)),
    #("answer", json.nullable(row.answer, answer)),
    ..attached
  ])
}

/// `parts` are the tasks that this one waits for.
pub fn view(task: tasks.Task, detail: Detail) -> Json {
  let assignee = case task.assignee {
    Some("agent") | Some("draft") -> task.assignee
    Some(_) -> Some("me")
    None -> None
  }
  let body = case detail {
    WithBody -> [#("body", json.string(task.body))]
    WithoutBody -> []
  }
  json.object(
    list.flatten([
      [
        #("id", json.string(task.task_id)),
        #("title", json.string(task.title)),
      ],
      body,
      [
        #("status", json.string(status(task.status))),
        #("assignee", json.nullable(assignee, json.string)),
        #("parts", json.array(task.parents, json.string)),
        #(
          "review_required",
          json.bool(task.acceptance == task_assignments.needs_review),
        ),
        #(
          "block",
          json.nullable(task.block, fn(block) {
            json.object([
              #("note", json.string(block.note)),
              #("code", json.nullable(block.code, json.string)),
            ])
          }),
        ),
        #("comment_count", json.int(task.comment_count)),
        #("priority", json.string(task_priority.to_text(task.priority))),
        #("revision", json.int(task.claim_no)),
        #("lease_expired", json.bool(task.lease_expired)),
        ..model_fields(task)
      ],
    ]),
  )
}

pub fn status(status: tasks.Status) -> String {
  case status {
    tasks.Todo -> "todo"
    tasks.Ready -> "ready"
    tasks.Running -> "running"
    tasks.Blocked -> "blocked"
    tasks.Review -> "review"
    tasks.Done -> "done"
    tasks.Cancelled -> "cancelled"
  }
}

// Board membership does not grant access to the payer's limits. Filter on
// read so that old cards and saved judge verdicts follow the same rule.
pub fn public_failure(code: String) -> String {
  case code {
    "person_limit_reached"
    | "team_limit_reached"
    | "key_limit_reached"
    | "budget_exhausted" -> "limit_reached"
    _ -> code
  }
}

//// How a task looks in an answer of the API.

import gleam/json.{type Json}
import gleam/list
import tasks

/// A closed task in a list is only a line.
pub fn listed(task: tasks.Task) -> Json {
  let closed = task.status == tasks.Done || task.status == tasks.Cancelled
  view(task, with_body: !closed)
}

/// `parts` are the tasks that this one waits for.
pub fn view(task: tasks.Task, with_body with_body: Bool) -> Json {
  let body = case with_body {
    True -> [#("body", json.string(task.body))]
    False -> []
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
        #("parts", json.array(task.parents, json.string)),
      ],
    ]),
  )
}

fn status(status: tasks.Status) -> String {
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

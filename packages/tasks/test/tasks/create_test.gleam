import gleam/list
import gleam/option.{Some}
import gleam/string
import tasks/checks
import tasks/domain.{NewTask}
import tasks/priority

fn task() -> domain.NewTask {
  NewTask(
    board_id: "b",
    task_id: "t",
    title: "Title",
    body: "",
    acceptance: domain.NoReview,
    parents: [],
    assignee: option.None,
    model: option.None,
    chat_model: option.None,
    priority: priority.Normal,
  )
}

pub fn a_new_task_refuses_bad_values_test() -> Nil {
  let long = string.repeat("a", 129)
  use #(given, expected) <- list.each([
    #(NewTask(..task(), board_id: ""), domain.Invalid("board_id")),
    #(NewTask(..task(), task_id: long), domain.Invalid("task_id")),
    #(NewTask(..task(), title: ""), domain.Invalid("title")),
    #(NewTask(..task(), title: "a\u{0000}"), domain.Invalid("title")),
    #(NewTask(..task(), body: "\u{0000}"), domain.Invalid("body")),
    #(NewTask(..task(), assignee: Some("")), domain.Invalid("assignee")),
    #(NewTask(..task(), assignee: Some(long)), domain.Invalid("assignee")),
    #(
      NewTask(..task(), assignee: Some("a\u{0000}")),
      domain.Invalid("assignee"),
    ),
    #(NewTask(..task(), model: Some("")), domain.Invalid("model")),
    #(
      NewTask(..task(), chat_model: Some("bad\u{0000}")),
      domain.Invalid("model"),
    ),
    #(NewTask(..task(), parents: ["a b"]), domain.Invalid("parents")),
    #(NewTask(..task(), parents: ["p", "t"]), domain.Cycle),
  ])
  assert checks.check_new_task(given) == Error(expected)
}

pub fn parents_are_sorted_and_unique_test() -> Nil {
  let given = NewTask(..task(), parents: ["b", "a", "b"])
  assert checks.check_new_task(given)
    == Ok(NewTask(..given, parents: ["a", "b"]))
}

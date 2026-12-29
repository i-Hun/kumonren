import gleam/list
import gleam/option.{Some}
import gleam/string
import tasks/create/handler
import tasks/domain.{NewTask}
import tasks/fake
import tasks/ports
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

fn refused(refusal: domain.Refusal) -> Result(domain.Step, ports.StoreError) {
  Error(ports.Refused(refusal))
}

pub fn a_bad_value_never_reaches_the_store_test() -> Nil {
  let store = fake.unreachable()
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
  assert handler.handle(store, given) == refused(expected)
}

pub fn parents_reach_the_store_sorted_and_unique_test() -> Nil {
  let store =
    ports.Store(..fake.unreachable(), create: fn(stored: domain.NewTask) {
      assert stored.parents == ["a", "b"]
      Ok(domain.Apply)
    })
  assert handler.handle(store, NewTask(..task(), parents: ["b", "a", "b"]))
    == Ok(domain.Apply)
}

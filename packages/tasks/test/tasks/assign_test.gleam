import gleam/list
import gleam/option.{None, Some}
import gleam/string
import tasks/assign/handler
import tasks/domain
import tasks/fake
import tasks/ports

pub fn a_bad_assignment_never_reaches_the_store_test() -> Nil {
  let store = fake.unreachable()
  let good =
    domain.Assignment("b", "t", 0, Some("person/a"), domain.NeedsReview, None)
  use #(given, field) <- list.each([
    #(domain.Assignment(..good, board_id: ""), "board_id"),
    #(domain.Assignment(..good, task_id: ""), "task_id"),
    #(domain.Assignment(..good, assignee: Some("")), "assignee"),
    #(domain.Assignment(..good, assignee: Some("a\u{0000}")), "assignee"),
    #(
      domain.Assignment(..good, assignee: Some(string.repeat("a", 129))),
      "assignee",
    ),
  ])
  assert handler.handle(store, given)
    == Error(ports.Refused(domain.Invalid(field)))
}

pub fn an_assignment_to_nobody_reaches_the_store_test() -> Nil {
  let store = fake.unreachable()
  assert handler.handle(
      store,
      domain.Assignment("b", "t", 0, None, domain.NoReview, None),
    )
    == Error(fake.called)
}

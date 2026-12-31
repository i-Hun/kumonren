import gleam/list
import gleam/option.{None, Some}
import gleam/order
import gleam/string
import launcher/handover

pub fn the_lists_survive_the_way_to_the_next_launcher_test() -> Nil {
  let lists = [#("a-1", Some(["pypi.org"])), #("b-2", None), #("c-3", Some([]))]
  let assert Ok(text) = handover.to_text(lists)
  assert handover.from_text(text) |> list.sort(by_name) == lists
  // The first launcher of an installation finds no text.
  assert handover.from_text("") == []
}

fn by_name(one: #(String, a), other: #(String, a)) -> order.Order {
  string.compare(one.0, other.0)
}

/// Kubernetes would refuse it, and with it the release.
pub fn a_text_that_no_lease_holds_is_not_written_test() -> Nil {
  let host = string.repeat("a", 250_000)
  assert handover.to_text([#("a-1", Some([host]))]) == Error(handover.TooLong)
}

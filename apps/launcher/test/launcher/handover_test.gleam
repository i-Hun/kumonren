import gleam/option.{None, Some}
import gleam/string
import launcher/handover
import launcher/hosts.{Handed}

pub fn the_lists_survive_the_way_to_the_next_launcher_test() -> Nil {
  let book = [
    Handed("a-1", Some([]), [#(Some(["pypi.org"]), 7), #(None, 8)]),
    Handed("b-2", None, [#(None, 8)]),
  ]
  let assert Ok(text) = handover.to_text(book)
  assert handover.from_text(text) == book
  // The first launcher of an installation finds no text.
  assert handover.from_text("") == []
}

/// Kubernetes would refuse it, and with it the release.
pub fn a_text_that_no_lease_holds_is_not_written_test() -> Nil {
  let host = string.repeat("a", 250_000)
  assert handover.to_text([Handed("a-1", Some([host]), [])])
    == Error(handover.TooLong)
}

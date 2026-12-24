import gleam/erlang/process
import gleam/option.{type Option, None, Some}
import launcher/hosts

fn book() -> hosts.Book {
  let book = hosts.new()
  let assert Ok(_) = hosts.start(book)
  book
}

fn operate(
  book: hosts.Book,
  allowed: Option(List(String)),
  work: fn() -> Nil,
) -> Option(List(String)) {
  let given = process.new_subject()
  let assert Ok(Nil) =
    hosts.with(
      book,
      "a-1",
      allowed,
      give: fn(in_force) {
        process.send(given, in_force)
        Ok(Nil)
      },
      work: fn() {
        work()
        Ok(Nil)
      },
    )
  let assert Ok(in_force) = process.receive(given, 1000)
  in_force
}

/// Two conversations of one person at the same time, one with a narrow agent.
pub fn operations_at_the_same_time_get_what_all_allow_test() -> Nil {
  let book = book()
  assert hosts.current(book, "a-1") == Error(Nil)
  let inner = process.new_subject()
  let outer =
    operate(book, Some(["pypi.org", "mirror.example.com"]), fn() {
      process.send(inner, operate(book, Some(["pypi.org"]), fn() { Nil }))
      process.send(inner, operate(book, None, fn() { Nil }))
    })
  assert outer == Some(["pypi.org", "mirror.example.com"])
  assert process.receive(inner, 1000) == Ok(Some(["pypi.org"]))
  assert process.receive(inner, 1000)
    == Ok(Some(["pypi.org", "mirror.example.com"]))
  // Alone again, the next operation gets its own list.
  assert operate(book, None, fn() { Nil }) == None
  assert hosts.current(book, "a-1") == Ok(None)
}

pub fn a_list_that_was_not_given_runs_nothing_test() -> Nil {
  let book = book()
  assert hosts.with(
      book,
      "a-1",
      Some([]),
      give: fn(_) { Error("refused") },
      work: fn() { Ok("ran") },
    )
    == Error("refused")
  assert operate(book, None, fn() { Nil }) == None
}

//// Lines as a terminal gives them, with the marks of a paste or without.

import cli/chat_screen.{type Input, Closed, Typed}
import cli/paste
import gleam/erlang/process.{type Subject}
import gleam/result

fn read(lines: List(String)) -> List(Input) {
  let left = process.new_subject()
  send(left, lines)
  let typed = process.new_subject()
  let line = fn() {
    process.receive(left, 0) |> result.replace_error(paste.NoLine)
  }
  paste.read(line, typed)
  all(typed)
}

fn send(to: Subject(a), values: List(a)) -> Nil {
  case values {
    [] -> Nil
    [value, ..rest] -> {
      process.send(to, value)
      send(to, rest)
    }
  }
}

fn all(subject: Subject(a)) -> List(a) {
  case process.receive(subject, 0) {
    Ok(one) -> [one, ..all(subject)]
    Error(Nil) -> []
  }
}

pub fn a_paste_is_one_message_with_the_words_around_it_test() -> Nil {
  assert read([
      "Why? \u{1b}[200~fn main() {",
      "  /stop",
      "",
      "}\u{1b}[201~ Tell me",
      "next ",
    ])
    == [
      Typed("Why? fn main() {\n  /stop\n\n} Tell me"),
      Typed("next"),
      Closed,
    ]
}

pub fn a_pasted_line_is_like_a_typed_one_test() -> Nil {
  assert read(["\u{1b}[200~/open plan\u{1b}[201~", "two"])
    == [Typed("/open plan"), Typed("two"), Closed]
}

pub fn a_second_paste_in_the_same_message_goes_on_test() -> Nil {
  assert read(["\u{1b}[200~a\u{1b}[201~ \u{1b}[200~b", "c\u{1b}[201~"])
    == [Typed("a b\nc"), Closed]
}

pub fn a_paste_that_the_input_cuts_is_not_lost_test() -> Nil {
  assert read(["\u{1b}[200~a", "b"]) == [Typed("a\nb"), Closed]
}

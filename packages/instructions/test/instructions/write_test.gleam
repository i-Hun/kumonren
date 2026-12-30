//// Invalid text needs no database; a real unavailable pool is reported.

import gleam/erlang/process
import gleam/string
import instructions
import pog
import storage

fn written(text: String) -> Result(Nil, instructions.Refusal) {
  let database = pog.named_connection(process.new_name("no_pool"))
  instructions.write(database, person: "p", text:, seen: 0)
}

pub fn the_length_is_counted_in_characters_test() -> Nil {
  let longest = string.repeat("я", instructions.max_characters)
  assert written(longest <> "я") == Error(instructions.TooLong)
  // One letter as a person sees it, two characters as the database counts.
  let accented = string.repeat("e\u{0301}", instructions.max_characters / 2 + 1)
  assert written(accented) == Error(instructions.TooLong)
}

pub fn a_text_that_cannot_be_stored_is_refused_before_its_length_test() -> Nil {
  let long = string.repeat("a", instructions.max_characters)
  assert written("a\u{0000}b") == Error(instructions.NotText)
  assert written(long <> "\u{0000}") == Error(instructions.NotText)
}

pub fn a_database_that_is_away_is_told_test() -> Nil {
  let assert Ok(config) =
    storage.fail_fast_pool(
      process.new_name("offline_pool"),
      "postgres://nobody@127.0.0.1:1/none",
      1,
    )
  let assert Ok(started) = pog.start(config)
  assert instructions.write(started.data, person: "p", text: "New.", seen: 0)
    == Error(instructions.Unavailable)
  process.send_exit(started.pid)
}

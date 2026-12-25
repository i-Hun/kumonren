//// What a conversation may be called, and what the list calls one that has no
//// name.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import sessions
import sessions/conversation_list/title

fn named(text: String) -> Option(String) {
  sessions.conversations.title(text)
  |> option.map(sessions.conversations.title_text)
}

pub fn a_title_is_trimmed_test() -> Nil {
  assert named("  Plan for May \n") == Some("Plan for May")
  assert named("Отпуск 🏖️") == Some("Отпуск 🏖️")
}

pub fn a_title_has_from_1_to_200_characters_test() -> Nil {
  assert named(string.repeat("я", 200)) == Some(string.repeat("я", 200))
  assert named(string.repeat("я", 201)) == None
  use blank <- list.each(["", "   ", "\n", "\u{00A0}", "\u{200B}\u{FEFF}"])
  assert named(blank) == None
}

/// One character on the screen may be many in the database.
pub fn a_title_cannot_hide_its_size_in_one_character_test() -> Nil {
  assert named("a" <> string.repeat("\u{0301}", 200)) == None
}

pub fn a_title_is_one_line_without_control_characters_test() -> Nil {
  use bad <- list.each([
    "\u{0000}", "\n", "\r", "\t", "\u{001B}", "\u{007F}", "\u{0085}", "\u{2028}",
    "\u{2029}", "\u{202E}", "\u{2066}",
  ])
  assert named("a" <> bad <> "b") == None
}

pub fn without_a_title_the_first_line_with_text_is_shown_test() -> Nil {
  assert title.of_message("\n \t\n  Compare \t the   reports\nof May")
    == "Compare the reports"
  assert title.of_message("one\r\ntwo") == "one"
  assert title.of_message("one\u{2028}two") == "one"
  assert title.of_message("a\u{0007}b") == "a b"
}

pub fn a_message_of_files_alone_is_called_by_the_first_name_test() -> Nil {
  let line = "[attached file 0123: May, June.csv, 6 bytes]"
  assert title.of_message(line <> "\n[attached file 4567: b.csv, 1 bytes]")
    == "May, June.csv"
  assert title.of_message("[attached file a draft]")
    == "[attached file a draft]"
  assert title.of_message("Read\n\n" <> line) == "Read"
}

pub fn a_long_first_line_is_cut_test() -> Nil {
  let fits = string.repeat("я", 80)
  assert title.of_message(fits) == fits
  let cut = title.of_message(fits <> "я")
  assert cut == string.repeat("я", 79) <> "…"
  assert string.length(cut) == 80
}

pub fn a_message_that_shows_nothing_still_has_a_title_test() -> Nil {
  use invisible <- list.each([
    "",
    "\u{200B}\u{FEFF}",
    "\u{00A0}\n\u{3000}",
    "\u{202E}\u{2069}",
  ])
  assert title.of_message(invisible) == "…"
}

//// The lines that the hub puts before an answer.

import gleam/string
import hub/answer
import hub/answer_note

const line =
  "No answer to \"Which month?\" came in time, so I went on with: November."

pub fn a_personal_answer_starts_with_the_lines_test() -> Nil {
  let stored = "{\"text\":\"Done.\"}"
  let plan = "The plan was carried out: 2 of 2 calls."
  let noted = answer_note.add(stored, [line, plan])
  assert answer.personal(noted) == Ok(line <> "\n" <> plan <> "\n\nDone.")
  assert answer_note.remove(noted, [line, plan]) == stored
}

pub fn a_comparison_keeps_its_fields_and_gets_a_note_test() -> Nil {
  let stored = "{\"aggregates\":[],\"deltas\":[]}"
  let noted = answer_note.add(stored, [line])
  assert noted
    == "{\"aggregates\":[],\"deltas\":[],\"note\":\"No answer to \\\"Which month?\\\" came in time, so I went on with: November.\"}"
  assert answer_note.remove(noted, [line]) == stored
}

pub fn a_replay_drops_only_the_note_that_the_hub_added_test() -> Nil {
  let stored =
    "{\"text\":\"" <> string.replace(line, "\"", "\\\"") <> "\\n\\nDone.\"}"
  let noted = answer_note.add(stored, [line])
  assert answer_note.remove(noted, [line]) == stored
}

pub fn without_a_line_the_answer_stays_as_it_is_test() -> Nil {
  let stored = "{\"text\":\"Done.\"}"
  assert answer_note.add(stored, []) == stored
  assert answer_note.remove(stored, []) == stored
}

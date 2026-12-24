//// The note that the hub puts before an answer when nobody answered a
//// question of the turn.

import gleam/string
import hub/answer
import hub/lapsed_note
import questions

const month = questions.Lapse(text: "Which month?", fallback: "November")

const line =
  "No answer to \"Which month?\" came in time, so I went on with: November."

pub fn a_personal_answer_starts_with_one_line_for_each_lapse_test() -> Nil {
  let stored = "{\"text\":\"Done.\"}"
  let year = questions.Lapse(text: "Which year?", fallback: "2026")
  let noted = lapsed_note.add(stored, [month, year])
  assert answer.personal(noted)
    == Ok(
      line
      <> "\nNo answer to \"Which year?\" came in time, so I went on with: 2026."
      <> "\n\nDone.",
    )
  assert lapsed_note.remove(noted, [month, year]) == stored
}

pub fn a_comparison_keeps_its_fields_and_gets_a_note_test() -> Nil {
  let stored = "{\"aggregates\":[],\"deltas\":[]}"
  let noted = lapsed_note.add(stored, [month])
  assert noted
    == "{\"aggregates\":[],\"deltas\":[],\"note\":\"No answer to \\\"Which month?\\\" came in time, so I went on with: November.\"}"
  assert lapsed_note.remove(noted, [month]) == stored
}

pub fn a_replay_drops_only_the_note_that_the_hub_added_test() -> Nil {
  let stored =
    "{\"text\":\"" <> string.replace(line, "\"", "\\\"") <> "\\n\\nDone.\"}"
  let noted = lapsed_note.add(stored, [month])
  assert lapsed_note.remove(noted, [month]) == stored
}

pub fn without_a_lapse_the_answer_stays_as_it_is_test() -> Nil {
  let stored = "{\"text\":\"Done.\"}"
  assert lapsed_note.add(stored, []) == stored
  assert lapsed_note.remove(stored, []) == stored
}

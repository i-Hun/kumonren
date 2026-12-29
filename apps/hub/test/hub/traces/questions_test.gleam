import history
import hub/traces/questions

pub fn the_note_of_the_engine_is_not_a_question_test() -> Nil {
  let note = history.project_context_opening <> " files"
  assert questions.of_turn([said(1, "why?"), said(2, note), said(3, "and?")])
    == ["why?", "and?"]
}

pub fn a_person_cannot_hide_the_question_test() -> Nil {
  let question = history.project_context_opening <> " typed by a person"
  assert questions.of_turn([said(1, question)]) == [question]
}

fn said(sequence: Int, text: String) -> history.Recorded {
  history.Recorded(sequence, history.Said(history.User(text)))
}

import gleam/option
import tasks/checks
import tasks/domain.{Attempt}

pub fn an_answer_needs_a_task_id_test() -> Nil {
  assert checks.check_attempt(Attempt("b", "", 1))
    == Error(domain.Invalid("task_id"))
}

pub fn a_note_with_a_zero_character_is_refused_test() -> Nil {
  assert checks.check_note(option.Some("a\u{0000}"))
    == Error(domain.Invalid("note"))
}

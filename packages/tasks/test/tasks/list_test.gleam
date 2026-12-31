import tasks/checks
import tasks/domain

pub fn an_empty_board_id_or_one_with_spaces_is_refused_test() -> Nil {
  assert checks.check_identifier("", "board_id")
    == Error(domain.Invalid("board_id"))
  assert checks.check_identifier("b b", "board_id")
    == Error(domain.Invalid("board_id"))
}

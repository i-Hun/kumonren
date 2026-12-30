import gleam/string
import rights/domain
import rights/team_profile/handler

pub fn a_display_name_is_one_nonempty_line_of_at_most_eighty_characters_test() -> Nil {
  let name = string.repeat("é", 80)
  assert handler.change(" " <> name <> " ", "compass", "ops")
    == Ok(handler.Profile("ops", name, "compass", True))
  assert handler.change(name <> "é", "compass", "ops")
    == Error(domain.Invalid("name"))
  assert handler.change("First\nSecond", "compass", "ops")
    == Error(domain.Invalid("name"))
  assert handler.change(" ", "compass", "ops") == Error(domain.Invalid("name"))
  assert handler.change("Operations", "arbitrary-icon", "ops")
    == Error(domain.Invalid("mark"))
}

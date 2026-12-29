import gleam/string
import people/domain

pub fn a_name_is_only_for_the_screen_test() -> Nil {
  assert domain.shown_name(" Ada ", "subject-1") == "Ada"
  assert domain.shown_name("", "subject-1") == "subject-1"
  assert domain.shown_name(" \u{0000}", "subject-1") == "subject-1"
  assert domain.shown_name("a\u{0000}b", "subject-1") == "ab"
  assert string.length(domain.shown_name(string.repeat("a", 500), "s")) == 200
}

import gleam/list
import gleam/option.{None, Some}
import gleam/string
import questions/domain

const months = ["November", "December"]

fn check(
  text: String,
  options: List(String),
  fallback: String,
  wait_seconds: Int,
) -> Result(Nil, domain.Rule) {
  domain.check_question(text:, options:, fallback:, wait_seconds:)
}

pub fn a_question_with_a_default_is_allowed_test() -> Nil {
  assert check("Which month?", months, "November", 60) == Ok(Nil)
  let five = ["1", "2", "3", "4", "5"]
  assert check("Which one?", five, "5", domain.max_wait_seconds) == Ok(Nil)
}

pub fn every_rule_of_a_question_refuses_test() -> Nil {
  let long = string.repeat("a", domain.option_limit + 1)
  let refused = [
    check("  ", months, "November", 60),
    check("a\u{0000}", months, "November", 60),
    check(string.repeat("a", domain.text_limit + 1), months, "November", 60),
    check("Which month?", ["November"], "November", 60),
    check("Which one?", ["1", "2", "3", "4", "5", "6"], "1", 60),
    check("Which month?", ["November", ""], "November", 60),
    check("Which month?", ["November", long], "November", 60),
    // In a list it would look like two options.
    check("Which month?", ["November", "May\n3. June"], "November", 60),
    // The same to a person who types it.
    check("Which month?", ["November", " november "], "November", 60),
    check("Which month?", months, "January", 60),
    check("Which month?", months, "November", 0),
    check("Which month?", months, "November", domain.max_wait_seconds + 1),
  ]
  let rules =
    list.map(refused, fn(result) {
      let assert Error(domain.Rule(text:)) = result
      text
    })
  assert list.length(list.unique(rules)) == 10
}

pub fn an_answer_has_text_and_a_limit_test() -> Nil {
  assert domain.check_answer("January, but only the first week") == Ok(Nil)
  let assert Error(_) = domain.check_answer(" ")
  let assert Error(_) = domain.check_answer("a\u{0000}")
  let long = string.repeat("a", domain.answer_limit + 1)
  let assert Error(_) = domain.check_answer(long)
  Nil
}

pub fn an_option_is_named_by_its_text_or_its_number_test() -> Nil {
  assert domain.option_named(months, " december ") == Some("December")
  assert domain.option_named(months, "2") == Some("December")
  assert domain.option_named(months, "0") == None
  assert domain.option_named(months, "-1") == None
  assert domain.option_named(months, "3") == None
  assert domain.option_named(months, "2 please") == None
  // An option may be a number itself.
  assert domain.option_named(["2", "1"], "1") == Some("1")
}

pub fn a_call_has_one_id_test() -> Nil {
  assert domain.id("t1", "c1") == domain.id("t1", "c1")
  assert domain.id("t1", "c1") != domain.id("t", "1c1")
  assert string.length(domain.id("t1", "c1")) == 68
}

import gleam/option.{None, Some}
import gleam/result
import gleam/string
import triggers/domain.{Draft, Once}

fn draft(name: String, prompt: String, plan: domain.Plan) -> domain.Draft {
  Draft(
    team: None,
    name:,
    prompt:,
    conversation: None,
    plan:,
    script: None,
    report: domain.Kept,
    destination: None,
  )
}

pub fn a_draft_needs_a_name_and_a_prompt_test() -> Nil {
  let plan = Once(10)
  assert domain.checked(draft("  Report ", "Do it", plan))
    == Ok(draft("Report", "Do it", plan))
  assert domain.checked(draft(" ", "Do it", plan)) == Error(domain.InvalidName)
  assert domain.checked(draft("a\nb", "Do it", plan))
    == Error(domain.InvalidName)
  assert domain.checked(draft("Report", "  ", plan))
    == Error(domain.InvalidPrompt)
}

pub fn a_script_is_some_text_of_a_bounded_length_test() -> Nil {
  let with = fn(script) {
    let base = draft("Report", "Do it", Once(10))
    domain.checked(domain.Draft(..base, script: Some(script)))
    |> result.replace(Nil)
  }
  assert with("df -h") == Ok(Nil)
  assert with("  ") == Error(domain.InvalidScript)
  assert with(string.repeat("a", domain.script_limit + 1))
    == Error(domain.InvalidScript)
}

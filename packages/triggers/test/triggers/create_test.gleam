import gleam/option.{type Option, None, Some}
import triggers/create/handler
import triggers/domain.{type Draft, type Start, Once}
import triggers/starts.{Calendar}

fn calendar() -> starts.Calendar(String) {
  Calendar(
    next: fn(_, _) { Error(starts.NoMatch) },
    wall: fn(instant, _) { Ok(instant) },
    instant: fn(wall, _) { Ok(wall) },
    known: fn(_) { Ok(True) },
  )
}

fn planned(
  name: String,
  at: Int,
) -> Result(#(Draft, Option(Start)), handler.NotCreated(String)) {
  let draft =
    domain.Draft(
      team: None,
      name:,
      prompt: "Do it",
      conversation: None,
      plan: Once(at),
      script: None,
      report: domain.Kept,
      destination: None,
    )
  handler.planned(calendar(), draft, now: 100)
}

pub fn planning_trims_the_name_and_finds_the_first_start_test() -> Nil {
  let assert Ok(#(draft, Some(start))) = planned("  Report  ", 101)
  assert draft.name == "Report"
  assert start == domain.Start(101, 101)
}

pub fn an_invalid_name_is_reported_before_a_past_start_test() -> Nil {
  assert planned("", 100) == Error(handler.Invalid(domain.InvalidName))
  assert planned("Report", 100) == Error(handler.Invalid(domain.NeverStarts))
}

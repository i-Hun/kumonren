//// Slice: send a version to review, publish or reject it. Review is the
//// quarantine: a text that does not pass the check gets neither in nor out.

import gleam/bool
import gleam/result
import skill_hub/change_state/postgres
import skill_hub/check
import skill_hub/domain
import skill_hub/store

/// `sha256` is the text that the person saw, so nobody publishes another one by
/// mistake.
pub type Command {
  Command(
    skill: domain.Key,
    version: Int,
    sha256: String,
    step: domain.Step,
    person: String,
  )
}

/// Submit and publish check the text once more. Reject never does, so that a
/// bad text can always leave the review.
pub fn handle(
  database: store.Database,
  offered: domain.Offered,
  command: Command,
) -> Result(domain.Outcome, store.Refusal) {
  let Command(skill:, version:, sha256:, step:, person:) = command
  use _ <- result.try(case step {
    domain.Reject -> Ok(Nil)
    // The rules may have become stricter since it was submitted.
    domain.Submit | domain.Publish -> pass(database, offered, command)
  })
  postgres.change(database, skill, version, sha256, step, person)
  |> result.map_error(domain.Refused)
}

/// The card is kept before the version is published, so nothing is ever
/// published without one. A card of a version that then stays unpublished does
/// no harm: it says only that this text passed.
fn pass(
  database: store.Database,
  offered: domain.Offered,
  command: Command,
) -> Result(Nil, store.Refusal) {
  let Command(skill:, version:, sha256:, step:, ..) = command
  use stored <- result.try(
    postgres.read(database, skill, version) |> result.map_error(domain.Refused),
  )
  // Otherwise the check would answer for another text than the step.
  use <- bool.guard(
    when: stored.sha256 != sha256,
    return: Error(domain.TextChanged),
  )
  use card <- result.try(
    check.text(skill.name, stored.text, offered)
    |> result.map_error(domain.CheckFailed),
  )
  case step {
    domain.Publish ->
      postgres.keep_card(database.connection, sha256, card)
      |> result.map_error(domain.Refused)
    domain.Submit | domain.Reject -> Ok(Nil)
  }
}

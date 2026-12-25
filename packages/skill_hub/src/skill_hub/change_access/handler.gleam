//// Slice: the owner of a skill lets another scope use it, or takes that back.

import gleam/bool
import gleam/result
import skill_hub/domain
import skill_hub/ports

/// `seen` is the number of the last change that the person saw, 0 without one.
pub type Command {
  Command(
    skill: domain.Key,
    with: String,
    grant: domain.Grant,
    seen: Int,
    person: String,
  )
}

/// Only the owner may do it. The same change of the same person again is
/// `Repeated`.
pub fn handle(
  store: ports.Store(refusal),
  command: Command,
) -> Result(domain.Outcome, domain.Refusal(refusal)) {
  use _ <- result.try(checked(command))
  // A skill never disappears and never changes its owner, so this stays true
  // until the change is written.
  use _ <- result.try(
    store.owned(command.skill) |> result.map_error(domain.Refused),
  )
  change(store, command, FirstLook)
}

fn checked(command: Command) -> Result(Nil, domain.Refusal(refusal)) {
  let Command(skill:, with:, seen:, person:, ..) = command
  use _ <- result.try(domain.check_identifier(with, "with"))
  use <- bool.guard(
    when: with == skill.scope,
    return: Error(domain.Invalid(field: "with")),
  )
  use <- bool.guard(
    when: seen < 0,
    return: Error(domain.Invalid(field: "seen")),
  )
  domain.check_identifier(person, "person")
}

type Look {
  FirstLook
  SecondLook
}

/// Two people may write the same number at once. The slower one looks again:
/// now the last change is there, so the second look always decides.
fn change(
  store: ports.Store(refusal),
  command: Command,
  look: Look,
) -> Result(domain.Outcome, domain.Refusal(refusal)) {
  let Command(skill:, with:, grant:, seen:, person:) = command
  use last <- result.try(
    store.last_access(skill, with) |> result.map_error(domain.Refused),
  )
  use outcome <- result.try(domain.change_access(last, grant:, seen:, person:))
  use <- bool.guard(when: outcome == domain.Repeated, return: Ok(outcome))
  use written <- result.try(
    store.add_access(
      skill,
      ports.NewAccess(with:, number: seen + 1, grant:, person:),
    )
    |> result.map_error(domain.Refused),
  )
  case written, look {
    ports.AccessWritten, FirstLook | ports.AccessWritten, SecondLook ->
      Ok(domain.Done)
    ports.NumberTaken, FirstLook -> change(store, command, SecondLook)
    ports.NumberTaken, SecondLook -> Error(domain.AccessChanged)
  }
}

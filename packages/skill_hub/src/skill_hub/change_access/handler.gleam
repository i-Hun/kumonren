//// Slice: the owner of a skill lets another scope use it, or takes that back.

import gleam/bool
import gleam/result
import skill_hub/change_access/postgres
import skill_hub/domain
import skill_hub/store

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
  database: store.Database,
  command: Command,
) -> Result(domain.Outcome, store.Refusal) {
  use _ <- result.try(checked(command))
  // A skill never disappears and never changes its owner, so this stays true
  // until the change is written.
  use _ <- result.try(
    postgres.owned(database, command.skill) |> result.map_error(domain.Refused),
  )
  change(database, command, FirstLook)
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
  database: store.Database,
  command: Command,
  look: Look,
) -> Result(domain.Outcome, store.Refusal) {
  let Command(skill:, with:, grant:, seen:, person:) = command
  use last <- result.try(
    postgres.last(database.connection, skill, with)
    |> result.map_error(domain.Refused),
  )
  use outcome <- result.try(domain.change_access(last, grant:, seen:, person:))
  use <- bool.guard(when: outcome == domain.Repeated, return: Ok(outcome))
  use written <- result.try(
    postgres.add(
      database.connection,
      skill,
      with:,
      number: seen + 1,
      grant:,
      person:,
    )
    |> result.map_error(domain.Refused),
  )
  case written, look {
    postgres.AccessWritten, FirstLook | postgres.AccessWritten, SecondLook ->
      Ok(domain.Done)
    postgres.NumberTaken, FirstLook -> change(database, command, SecondLook)
    postgres.NumberTaken, SecondLook -> Error(domain.AccessChanged)
  }
}

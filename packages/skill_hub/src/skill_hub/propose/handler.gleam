//// Slice: whoever may use a skill of another scope proposes a change to it from
//// a scope where they write.

import gleam/bool
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import skill_hub/bundle
import skill_hub/check
import skill_hub/domain
import skill_hub/ports

/// The person chooses `id`, so a repeat after a lost answer proposes nothing
/// twice.
pub type Command {
  Command(
    skill: domain.Key,
    /// Where the person may use what is published.
    using: List(String),
    from: String,
    id: String,
    base: Int,
    files: List(domain.File),
    note: String,
    person: String,
  )
}

/// The check comes first, so the owner never gets a text that could hide
/// something from them.
pub fn handle(
  store: ports.Store(refusal),
  command: Command,
) -> Result(domain.Outcome, domain.Refusal(refusal)) {
  let Command(skill:, using:, from:, id:, base:, files:, note:, person:) =
    command
  use _ <- result.try(checked(command))
  use base_digest <- result.try(find_base(store, command))
  let body = bundle.encode(files)
  use _ <- result.try(domain.check_size(body))
  use _ <- result.try(
    check.text(skill.name, body, store.offered)
    |> result.map_error(domain.CheckFailed),
  )
  let sha256 = domain.digest(body)
  // Nothing is changed.
  use <- bool.guard(
    when: sha256 == base_digest,
    return: Error(domain.Invalid(field: "files")),
  )
  add(
    store,
    skill.scopes,
    using,
    ports.NewProposal(
      id:,
      scope: skill.scope,
      name: skill.name,
      from:,
      base:,
      body:,
      sha256:,
      note:,
      person:,
    ),
  )
}

fn checked(command: Command) -> Result(Nil, domain.Refusal(refusal)) {
  let Command(skill:, from:, id:, note:, person:, ..) = command
  use <- bool.guard(
    // For a skill of their own scope a person saves a draft.
    when: from == skill.scope || !list.contains(skill.scopes, from),
    return: Error(domain.Invalid(field: "from")),
  )
  use _ <- result.try(domain.check_identifier(id, "id"))
  use _ <- result.try(domain.check_sentence(note, "note"))
  domain.check_identifier(person, "person")
}

/// The digest of the version that the proposal changes. Only a version that was
/// in use counts: the others are not for the eyes of this person.
fn find_base(
  store: ports.Store(refusal),
  command: Command,
) -> Result(String, domain.Refusal(refusal)) {
  let Command(skill:, using:, base:, ..) = command
  use usable <- result.try(is_usable(store, skill, using))
  use <- bool.guard(when: !usable, return: Error(domain.NotFound))
  let owner = domain.Key(..skill, scopes: [skill.scope])
  use found <- result.try(
    store.shown(owner, base) |> result.map_error(domain.Refused),
  )
  option.to_result(found, domain.NotFound)
}

fn is_usable(
  store: ports.Store(refusal),
  skill: domain.Key,
  using: List(String),
) -> Result(Bool, domain.Refusal(refusal)) {
  use <- bool.guard(when: list.contains(using, skill.scope), return: Ok(True))
  store.list_shared(using)
  |> result.map(fn(reach: ports.Reach) {
    list.contains(reach.shared, #(skill.scope, skill.name))
  })
  |> result.map_error(domain.Refused)
}

fn add(
  store: ports.Store(refusal),
  scopes: List(String),
  using: List(String),
  new: ports.NewProposal,
) -> Result(domain.Outcome, domain.Refusal(refusal)) {
  use written <- result.try(
    store.add_proposal(new) |> result.map_error(domain.Refused),
  )
  case written {
    ports.ProposalWritten -> Ok(domain.Done)
    ports.IdTaken -> compare(store, scopes, using, new)
  }
}

/// The proposal that has this id already: the same one, or another.
fn compare(
  store: ports.Store(refusal),
  scopes: List(String),
  using: List(String),
  new: ports.NewProposal,
) -> Result(domain.Outcome, domain.Refusal(refusal)) {
  use found <- result.try(
    store.find_proposal(scopes, using, new.id)
    |> result.map_error(domain.Refused),
  )
  case found {
    Some(#(stored, _)) ->
      case is_same(stored, new) {
        True -> Ok(domain.Repeated)
        False -> Error(domain.ProposalIdReused)
      }
    None -> Error(domain.ProposalIdReused)
  }
}

fn is_same(stored: domain.Proposal, new: ports.NewProposal) -> Bool {
  stored.scope == new.scope
  && stored.name == new.name
  && stored.from == new.from
  && stored.base == new.base
  && stored.sha256 == new.sha256
  && stored.note == new.note
  && stored.proposed_by == new.person
}

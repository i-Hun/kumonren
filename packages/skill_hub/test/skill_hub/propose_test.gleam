//// Proposal validation, visibility and the identity of an idempotent retry.

import gleam/list
import gleam/string
import registry
import skill_hub
import skill_hub/database
import skill_hub/domain
import skill_hub/fake
import skill_hub/propose/handler
import skill_hub/propose/postgres

pub fn a_known_id_repeats_only_the_same_proposal_test() -> Nil {
  let same = fake.proposal("abc")
  let new =
    postgres.NewProposal(
      id: same.id,
      scope: same.scope,
      name: same.name,
      from: same.from,
      base: same.base,
      body: "",
      sha256: same.sha256,
      note: same.note,
      person: same.proposed_by,
    )
  assert handler.is_same(same, new)
  use other <- list.each([
    domain.Proposal(..same, scope: "team/legal"),
    domain.Proposal(..same, name: "year-report"),
    domain.Proposal(..same, from: "person/eve"),
    domain.Proposal(..same, base: 2),
    domain.Proposal(..same, sha256: "other"),
    domain.Proposal(..same, note: "Other."),
    domain.Proposal(..same, proposed_by: "bob"),
  ])
  assert !handler.is_same(other, new)
}

pub fn proposals_must_change_a_version_that_was_in_use_and_pass_the_check_test() -> Nil {
  use database <- database.with_db
  let store = skill_hub.postgres(database)
  let owner = database.fresh()
  let other = database.fresh()
  database.in_use(database, owner)
  let assert Ok(registry.Done) =
    database.save(store, owner, 2, database.skill(owner))
  let files = database.skill(owner)
  let propose = fn(base, files) {
    skill_hub.propose(
      store,
      scopes: [other],
      using: [owner],
      from: other,
      scope: owner,
      name: "month-report",
      id: other,
      base:,
      files:,
      note: "Adds the rates of May.",
      person: "eve",
    )
  }
  let invalid = Error(skill_hub.Refused(registry.Invalid("files")))
  let bad = [skill_hub.File("notes.md", "a\u{202E}b"), ..files]
  assert propose(2, bad) == Error(skill_hub.Refused(registry.NotFound))
  assert propose(1, bad)
    == Error(
      skill_hub.CheckFailed([
        skill_hub.Finding("notes.md", "hidden_character", "U+202E"),
      ]),
    )
  assert propose(1, files) == invalid
  assert propose(1, [
      skill_hub.File("long.txt", string.repeat("a", 1_000_000)),
      ..files
    ])
    == invalid
  assert skill_hub.list_proposals(store, scopes: [owner], using: [owner])
    == Ok([])
}

pub fn invalid_input_is_refused_before_looking_for_the_base_test() -> Nil {
  use database <- database.with_db
  let store = skill_hub.postgres(database)
  let owner = database.fresh()
  let other = database.fresh()
  let call = fn(from, id, note, person) {
    skill_hub.propose(
      store,
      scopes: [other, owner],
      using: [other, owner],
      from:,
      scope: owner,
      name: "month-report",
      id:,
      base: 3,
      files: [],
      note:,
      person:,
    )
  }
  let invalid = fn(field) { Error(skill_hub.Refused(registry.Invalid(field))) }
  assert call("team/legal", "p1", "a", "eve") == invalid("from")
  assert call(owner, "p1", "a", "eve") == invalid("from")
  assert call(other, "", "a", "eve") == invalid("id")
  assert call(other, "p1", " ", "eve") == invalid("note")
  assert call(other, "p1", "a\u{202E}b", "eve") == invalid("note")
  assert call(other, "p1", string.repeat("a", 2001), "eve") == invalid("note")
  assert call(other, "p1", "a", "") == invalid("person")
}

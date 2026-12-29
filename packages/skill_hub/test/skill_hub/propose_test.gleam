//// Behaviour of the propose slice with a fake store.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import registry
import skill_hub
import skill_hub/bundle
import skill_hub/domain
import skill_hub/fake
import skill_hub/ports

fn files() -> List(skill_hub.File) {
  list.map(fake.files(), fn(file) { skill_hub.File(file.path, file.text) })
}

fn digest() -> String {
  domain.digest(bundle.encode(fake.files()))
}

fn propose(
  store: skill_hub.Store,
  files: List(skill_hub.File),
) -> Result(registry.Outcome, skill_hub.Refusal) {
  skill_hub.propose(
    store,
    scopes: ["person/eve", "team/sales"],
    using: ["company", "team/sales"],
    from: "team/sales",
    scope: "team/finance",
    name: "month-report",
    id: "p1",
    base: 3,
    files:,
    note: "Adds the rates of May.",
    person: "eve",
  )
}

/// The skill is shared with the team, and version 3 was in use.
fn using(base: Option(String)) -> skill_hub.Store {
  ports.Store(
    ..fake.unreachable(),
    list_shared: fn(scopes) {
      assert scopes == ["company", "team/sales"]
      Ok(ports.Reach([#("team/finance", "month-report")], []))
    },
    shown: fn(key, number) {
      assert key == fake.key
      assert number == 3
      Ok(base)
    },
  )
}

pub fn a_checked_proposal_reaches_the_store_test() -> Nil {
  let store =
    ports.Store(..using(Some("old")), add_proposal: fn(new) {
      assert new
        == ports.NewProposal(
          id: "p1",
          scope: "team/finance",
          name: "month-report",
          from: "team/sales",
          base: 3,
          body: bundle.encode(fake.files()),
          sha256: digest(),
          note: "Adds the rates of May.",
          person: "eve",
        )
      Ok(ports.ProposalWritten)
    })
  assert propose(store, files()) == Ok(registry.Done)
}

pub fn a_known_id_is_a_repeat_or_another_proposal_test() -> Nil {
  let same = fake.proposal(digest())
  let store = fn(found) {
    ports.Store(
      ..using(Some("old")),
      add_proposal: fn(_) { Ok(ports.IdTaken) },
      find_proposal: fn(scopes, using, id) {
        assert scopes == ["person/eve", "team/sales"]
        assert using == ["company", "team/sales"]
        assert id == "p1"
        Ok(option.map(found, fn(proposal) { #(proposal, "") }))
      },
    )
  }
  assert propose(store(Some(same)), files()) == Ok(registry.Repeated)
  use other <- list.each([
    None,
    Some(domain.Proposal(..same, scope: "team/legal")),
    Some(domain.Proposal(..same, name: "year-report")),
    Some(domain.Proposal(..same, from: "person/eve")),
    Some(domain.Proposal(..same, base: 2)),
    Some(domain.Proposal(..same, sha256: "other")),
    Some(domain.Proposal(..same, note: "Other.")),
    Some(domain.Proposal(..same, proposed_by: "bob")),
  ])
  assert propose(store(other), files()) == Error(skill_hub.ProposalIdReused)
}

pub fn only_who_may_use_the_skill_proposes_test() -> Nil {
  let store =
    ports.Store(..using(Some("old")), list_shared: fn(_) {
      Ok(ports.Reach([#("team/finance", "year-report")], []))
    })
  assert propose(store, files()) == Error(skill_hub.Refused(registry.NotFound))
}

/// A skill of the whole company is shared with nobody and used by everyone.
pub fn a_skill_of_the_company_takes_proposals_test() -> Nil {
  let store =
    ports.Store(
      ..fake.unreachable(),
      shown: fn(key: domain.Key, _) {
        assert key.scope == "company"
        assert key.scopes == ["company"]
        Ok(Some("old"))
      },
      add_proposal: fn(new: ports.NewProposal) {
        assert #(new.scope, new.from) == #("company", "personal/eve")
        Ok(ports.ProposalWritten)
      },
    )
  assert skill_hub.propose(
      store,
      scopes: ["personal/eve"],
      using: ["personal/eve", "company"],
      from: "personal/eve",
      scope: "company",
      name: "month-report",
      id: "p1",
      base: 3,
      files: files(),
      note: "Adds the rates of May.",
      person: "eve",
    )
    == Ok(registry.Done)
}

pub fn a_version_that_was_never_in_use_is_absent_test() -> Nil {
  assert propose(using(None), files())
    == Error(skill_hub.Refused(registry.NotFound))
}

pub fn a_bad_text_never_reaches_the_owner_test() -> Nil {
  let bad = [skill_hub.File("notes.md", "a\u{202E}b"), ..files()]
  assert propose(using(Some("old")), bad)
    == Error(
      skill_hub.CheckFailed([
        skill_hub.Finding("notes.md", "hidden_character", "U+202E"),
      ]),
    )
}

pub fn a_proposal_changes_something_and_fits_test() -> Nil {
  let invalid = Error(skill_hub.Refused(registry.Invalid("files")))
  assert propose(using(Some(digest())), files()) == invalid
  let long = skill_hub.File("long.txt", string.repeat("a", 1_000_000))
  assert propose(using(Some("old")), [long, ..files()]) == invalid
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  let call = fn(from, id, note, person) {
    skill_hub.propose(
      fake.unreachable(),
      scopes: ["team/sales", "team/finance"],
      using: ["team/sales", "team/finance"],
      from:,
      scope: "team/finance",
      name: "month-report",
      id:,
      base: 3,
      files: files(),
      note:,
      person:,
    )
  }
  let invalid = fn(field) { Error(skill_hub.Refused(registry.Invalid(field))) }
  // Not a scope of this person, and the owner itself.
  assert call("team/legal", "p1", "a", "eve") == invalid("from")
  assert call("team/finance", "p1", "a", "eve") == invalid("from")
  assert call("team/sales", "", "a", "eve") == invalid("id")
  assert call("team/sales", "p1", " ", "eve") == invalid("note")
  assert call("team/sales", "p1", "a\u{202E}b", "eve") == invalid("note")
  assert call("team/sales", "p1", string.repeat("a", 2001), "eve")
    == invalid("note")
  assert call("team/sales", "p1", "a", "") == invalid("person")
}

//// What this module needs from the outside. A port is a record of functions;
//// tests pass a fake, the application passes an adapter.
////
//// `refusal` is the refusal of the registry. The handlers pass it on and never
//// look into it, so they do not depend on the registry.

import gleam/dict.{type Dict}
import gleam/option.{type Option}
import skill_hub/domain.{
  type Access, type AccessChange, type Card, type Key, type Listed, type Outcome,
  type Proposal, type Stored,
}
import skill_hub/outside

pub type Draft {
  Draft(version: Int, text: String, seen: Option(String), person: String)
}

pub type Change {
  Change(version: Int, sha256: String, step: domain.Step, person: String)
}

pub type NewAccess {
  NewAccess(with: String, number: Int, given: Bool, person: String)
}

pub type NewProposal {
  NewProposal(
    id: String,
    scope: String,
    name: String,
    from: String,
    base: Int,
    body: String,
    sha256: String,
    note: String,
    person: String,
  )
}

pub type NewDecision {
  NewDecision(
    scopes: List(String),
    id: String,
    /// As in `domain.Decided`.
    result: Result(Int, String),
    person: String,
  )
}

pub type NewImport {
  NewImport(
    /// The caller chooses it.
    id: String,
    scope: String,
    source: outside.Source,
    package: outside.Package,
    person: String,
  )
}

pub type Store(refusal) {
  Store(
    /// Writes the drafts of a package and where they came from, together.
    import_package: fn(NewImport) -> Result(outside.Imported, refusal),
    list_imports: fn(List(String)) -> Result(List(outside.Imported), refusal),
    /// Where a version came from, with the digest of the text as imported.
    origin: fn(Key, Int) -> Result(Option(#(outside.Source, String)), refusal),
    save_draft: fn(Key, Draft) -> Result(Outcome, refusal),
    change_state: fn(Key, Change) -> Result(Outcome, refusal),
    /// A version in any state.
    read_version: fn(Key, Int) -> Result(Stored, refusal),
    /// The published version under a label.
    read_label: fn(Key, String) -> Result(Stored, refusal),
    /// Keeps the card of a text that passed the check. A repeat changes nothing.
    keep_card: fn(String, Card) -> Result(Nil, refusal),
    /// The cards of these digests, for those that have one.
    find_cards: fn(List(String)) -> Result(Dict(String, Card), refusal),
    /// Refuses unless the skill exists and the person acts for its owner.
    owned: fn(Key) -> Result(Nil, refusal),
    last_access: fn(Key, String) -> Result(Option(Access), refusal),
    /// `False` when this number is taken already: nothing was written.
    add_access: fn(Key, NewAccess) -> Result(Bool, refusal),
    list_access: fn(Key) -> Result(List(AccessChange), refusal),
    /// For the installation only: scope, name and the scope that may use it,
    /// of every skill that is shared now.
    current_shares: fn() -> Result(List(#(String, String, String)), refusal),
    /// For the installation only: takes back every share that is not among
    /// these, records this name, and tells how many it took back.
    limit_shares: fn(List(#(String, String, String)), String) ->
      Result(Int, refusal),
    /// Scope and name of the skills that are shared with one of these scopes.
    list_shared: fn(List(String)) -> Result(List(#(String, String)), refusal),
    /// The digest of a version that a label shows or has shown.
    shown: fn(Key, Int) -> Result(Option(String), refusal),
    /// `False` when this id is taken already: nothing was written.
    add_proposal: fn(NewProposal) -> Result(Bool, refusal),
    /// The proposals that one of the first scopes got, and those that it sent
    /// while one of the second scopes may still use the skill.
    list_proposals: fn(List(String), List(String)) ->
      Result(List(Proposal), refusal),
    /// One of the same proposals with its text.
    find_proposal: fn(List(String), List(String), String) ->
      Result(Option(#(Proposal, String)), refusal),
    /// Decides by `domain.decide`. A proposal that is taken and its draft are
    /// written together or not at all.
    decide_proposal: fn(NewDecision) -> Result(Outcome, domain.Refusal(refusal)),
    /// The version under a label of every skill of these scopes and of these
    /// single skills.
    list_label: fn(List(String), List(#(String, String)), String) ->
      Result(List(Listed), refusal),
  )
}

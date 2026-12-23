//// What this module needs from the outside. A port is a record of functions;
//// tests pass a fake, the application passes an adapter.
////
//// `refusal` is the refusal of the registry. The handlers pass it on and never
//// look into it, so they do not depend on the registry.

import gleam/dict.{type Dict}
import gleam/option.{type Option}
import skill_hub/domain.{
  type Access, type AccessChange, type Card, type Key, type Listed, type Outcome,
  type Stored,
}

pub type Draft {
  Draft(version: Int, text: String, seen: Option(String), person: String)
}

pub type Change {
  Change(version: Int, sha256: String, step: domain.Step, person: String)
}

pub type NewAccess {
  NewAccess(with: String, number: Int, given: Bool, person: String)
}

pub type Store(refusal) {
  Store(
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
    /// Scope and name of the skills that are shared with one of these scopes.
    list_shared: fn(List(String)) -> Result(List(#(String, String)), refusal),
    /// The version under a label of every skill of these scopes and of these
    /// single skills.
    list_label: fn(List(String), List(#(String, String)), String) ->
      Result(List(Listed), refusal),
  )
}

//// What this module needs from the outside. A port is a record of functions;
//// tests pass a fake, the application passes an adapter.
////
//// `refusal` is the refusal of the registry. The handlers pass it on and never
//// look into it, so they do not depend on the registry.

import gleam/option.{type Option}
import skill_hub/domain.{type Card, type Key, type Outcome, type Stored}

pub type Draft {
  Draft(version: Int, text: String, seen: Option(String), person: String)
}

pub type Change {
  Change(version: Int, sha256: String, step: domain.Step, person: String)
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
    find_card: fn(String) -> Result(Option(Card), refusal),
  )
}

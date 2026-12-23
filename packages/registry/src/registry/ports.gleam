//// What this module needs from the outside. A port is a record of functions;
//// tests pass a fake, the application passes an adapter.

import gleam/option.{type Option}
import registry/domain

pub type StoreError {
  /// A rule refused the call. Nothing was written.
  Refused(domain.Refusal)
  /// Not stored, or unknown. The same call may be sent again.
  StoreUnavailable
  /// A defect. Sending again will not help.
  StoreDefect(detail: String)
}

pub type Draft {
  Draft(version: Int, text: domain.Text, seen: Option(String), person: String)
}

pub type Change {
  Change(version: Int, sha256: String, step: domain.Step, person: String)
}

pub type LabelMove {
  LabelMove(label: String, version: Int, seen: Int, person: String)
}

pub type Wanted {
  Wanted(
    scopes: List(String),
    kind: domain.Kind,
    singles: List(#(String, String)),
    label: String,
  )
}

pub type Store {
  Store(
    save_draft: fn(domain.Target, Draft) -> Result(domain.Outcome, StoreError),
    change_state: fn(domain.Target, Change) ->
      Result(domain.Outcome, StoreError),
    move_label: fn(domain.Target, LabelMove) ->
      Result(domain.Outcome, StoreError),
    read_version: fn(domain.Target, domain.Selector) ->
      Result(#(domain.Version, String), StoreError),
    list_labelled: fn(Wanted) -> Result(List(domain.Listed), StoreError),
    list_newest: fn(List(String), domain.Kind) ->
      Result(List(domain.Listed), StoreError),
    read_history: fn(domain.Target) -> Result(domain.History, StoreError),
  )
}

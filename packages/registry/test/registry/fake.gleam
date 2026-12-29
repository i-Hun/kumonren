//// Fake stores for handler tests. Every function that a test does not replace
//// fails with a defect, so an unexpected call is visible in the result.

import gleam/time/timestamp
import registry
import registry/domain
import registry/ports

pub const scopes = ["team/finance"]

pub const record =
  registry.Record(
    scope: "team/finance",
    kind: registry.Skill,
    name: "month-report",
  )

pub fn unreachable() -> ports.Store {
  let unused = ports.StoreDefect(detail: "the store must not be called")
  ports.Store(
    save_draft: fn(_, _) { Error(unused) },
    change_state: fn(_, _) { Error(unused) },
    move_label: fn(_, _) { Error(unused) },
    read_version: fn(_, _) { Error(unused) },
    list_labelled: fn(_) { Error(unused) },
    list_newest: fn(_, _) { Error(unused) },
    read_history: fn(_) { Error(unused) },
  )
}

/// Every error of a store with what the caller must get for it.
pub fn errors() -> List(#(ports.StoreError, registry.Refusal)) {
  [
    #(ports.StoreUnavailable, registry.TryAgain),
    #(ports.StoreDefect(detail: "x"), registry.Failed(detail: "x")),
    #(ports.Refused(domain.NotFound), registry.NotFound),
    #(
      ports.Refused(domain.WrongState(domain.Rejected)),
      registry.WrongState(registry.Rejected),
    ),
  ]
}

pub fn is_record(target: domain.Target) -> Bool {
  domain.scope(target) == "team/finance"
  && domain.kind(target) == domain.Skill
  && domain.name(target) == "month-report"
  && domain.scopes(target) == scopes
}

pub fn stored(
  number: Int,
  state: domain.State,
  text: String,
) -> domain.Version {
  let assert Ok(text) = domain.text(text)
  domain.Version(
    number:,
    state:,
    sha256: domain.sha256(text),
    author: "ann",
    changed_by: "bob",
    changed_at: timestamp.from_unix_seconds(0),
  )
}

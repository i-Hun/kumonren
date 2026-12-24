//// What this module needs from the outside. A port is a record of functions;
//// tests pass a fake, the application passes an adapter. Every function checks
//// the access of the person against what is stored at the time of the call.

import memory/domain

/// Why the store did not do a step.
pub type StoreError {
  /// A rule refused the call. Nothing was written.
  Refused(domain.Refusal)
  /// Not stored, or unknown. The same call may be sent again.
  StoreUnavailable
  /// A defect. Sending again will not help.
  StoreDefect(detail: String)
}

/// A record that a person names, by the path under which they name it.
pub type Named {
  Named(person: String, place: domain.Place, record_id: String)
}

/// `copy_id` becomes the id of the copy, unless the team has one already.
pub type NewShare {
  NewShare(person: String, record_id: String, team: String, copy_id: String)
}

/// The id of the copy that the team has now.
pub type Copy {
  Copy(record_id: String, step: domain.Step)
}

/// The person comes first in every call: the store checks their access itself.
pub type Store {
  Store(
    /// Person, id and text.
    add: fn(String, String, String) -> Result(domain.Step, StoreError),
    /// The person.
    list_own: fn(String) -> Result(List(domain.Record), StoreError),
    /// Person and team.
    list_team: fn(String, String) -> Result(List(domain.Record), StoreError),
    /// The record and its new text.
    correct: fn(Named, String) -> Result(Nil, StoreError),
    delete: fn(Named) -> Result(Nil, StoreError),
    share: fn(NewShare) -> Result(Copy, StoreError),
  )
}

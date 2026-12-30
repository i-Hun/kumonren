//// Checked commands, stored rows and failures shared by rights slices.

import gleam/option.{type Option}
import gleam/time/timestamp.{type Timestamp}
import rights/domain

/// Why the store did not do a step.
pub type StoreError {
  /// A rule refused the call. Nothing was written.
  Refused(domain.Refusal)
  /// Not stored, or unknown. The same call may be sent again.
  StoreUnavailable
  /// A defect. Sending again will not help.
  StoreDefect(detail: String)
}

/// A checked wish. `person` is who changes the role of `member`.
pub type NewRole {
  NewRole(
    scope: domain.Scope,
    member: String,
    role: Option(domain.Role),
    seen: Int,
    person: String,
  )
}

/// A checked conversation. `id` is used only when it has to be started.
pub type NewSession {
  /// `team` is the scope `team/<name>`, none for a personal conversation.
  NewSession(person: String, name: String, id: String, team: Option(String))
}

/// `team` is the scope `team/<name>`, `held` what the person has now.
pub type SessionRight {
  SessionRight(person: String, team: Option(String), held: List(domain.Held))
}

/// One change of the role of `member`, numbered from 1 in its scope.
pub type RoleChange {
  RoleChange(
    member: String,
    number: Int,
    role: Option(domain.Role),
    changed_by: String,
    changed_at: Timestamp,
  )
}

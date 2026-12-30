//// What this module needs from the outside. A port is a record of functions;
//// tests pass a fake, the application passes an adapter.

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

/// Each writing function reads the roles again under a lock and decides there.
pub type Store {
  Store(
    /// The roles that a person has now, read from the database at every call.
    held: fn(String) -> Result(List(domain.Held), StoreError),
    find_scope: fn(domain.Scope) -> Result(domain.Presence, StoreError),
    /// Every team, by name.
    list_teams: fn() -> Result(List(domain.Scope), StoreError),
    /// The team and the person who creates it.
    create_team: fn(domain.Scope, String) -> Result(domain.Outcome, StoreError),
    /// The right of the person is checked under the lock of the change.
    change_role: fn(NewRole) -> Result(domain.Outcome, StoreError),
    first_administrator: fn(String, domain.Place) ->
      Result(domain.Outcome, StoreError),
    /// The person and who shuts them out.
    remove_person: fn(String, String) -> Result(Nil, StoreError),
    /// The same for an administrator, whose right is checked under the lock of
    /// the removal. The last administrator stays.
    shut_out: fn(String, String) -> Result(Nil, StoreError),
    list_roles: fn(domain.Scope) -> Result(List(RoleChange), StoreError),
    /// The session that the person has under this name, a new one if none.
    open_session: fn(NewSession) -> Result(String, StoreError),
    /// Person, name and the scope of the team.
    find_session: fn(String, String, Option(String)) ->
      Result(String, StoreError),
    find_owner: fn(String) -> Result(String, StoreError),
    /// The session, and the person of a session that nobody started here.
    find_right: fn(String, String) -> Result(SessionRight, StoreError),
  )
}

//// Public entry of the rights module. Other packages import only this file.
//// Callers authenticate active people. The registry and skills use the same
//// scopes: `personal/<person>`, `team/<name>`, and `company`.
////
//// | | own scope | lead | member | everyone in `company` |
//// |---|---|---|---|---|
//// | `Use` | yes | yes | yes | yes |
//// | `Write` | yes | yes | yes | no |
//// | `Publish` | yes | yes | no | no |
//// All else is denied. The company lead manages teams without seeing into them,
//// its auditor only reads how it is managed, its operator also runs it. Names of
//// conversations are private. Revocation counts from the next read on.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/time/timestamp.{type Timestamp}
import pog
import rights/change_role/handler as change_role_handler
import rights/check_right/handler as check_right_handler
import rights/create_team/handler as create_team_handler
import rights/domain
import rights/find_owner/handler as find_owner_handler
import rights/find_owner/postgres as find_owner_postgres
import rights/find_scope/handler as find_scope_handler
import rights/find_session/handler as finding
import rights/first_administrator/handler as first_administrator_handler
import rights/follow_directory/postgres as follow_directory
import rights/follow_directory/rules
import rights/list_managed/handler as list_managed_handler
import rights/list_roles/handler as list_roles_handler
import rights/list_scopes/handler as list_scopes_handler
import rights/list_sessions/postgres as list_sessions
import rights/open_session/handler as open_session_handler
import rights/ports
import rights/postgres as shared
import rights/remove_person/handler as remove_person_handler
import rights/require_administrator/handler as require_administrator_handler
import rights/restore_roles/postgres as restore_roles
import rights/shut_out/handler as shut_out_handler
import rights/store as route
import rights/team_profile/handler as team_profile
import rights/team_profile/postgres as team_profile_postgres

/// A role in a team, or in `company`, where a lead is an administrator.
pub type Role {
  Member
  Lead
  Auditor
  Operator
}

/// What a person wants to do in a scope; each includes the ones before it.
pub type Action {
  /// Find and read what is published, and work with it.
  Use
  /// Also see drafts and history, save a draft, send it to review and propose
  /// a change to a record of another scope.
  Write
  /// Also publish or reject, move a label, share with another scope and decide
  /// on a proposal.
  Publish
}

/// One change of the role of `member`. `None` took the role away.
pub type RoleChange {
  RoleChange(
    member: String,
    number: Int,
    role: Option(Role),
    changed_by: String,
    changed_at: Timestamp,
  )
}

/// Whose conversation a session is and what this person may use now.
pub type SessionRight {
  SessionRight(
    person: String,
    /// The scope `team/<name>` of a team conversation, `None` for a personal one.
    team: Option(String),
    /// As `scopes` answers for `Use`.
    scopes: List(String),
  )
}

/// The display identity of a team, with the reader's ability to change it.
pub type TeamProfile =
  team_profile.Profile

pub fn team_profiles(
  database: pog.Connection,
  person: String,
  team: Option(String),
) -> Result(List(TeamProfile), Refusal) {
  team_profile_postgres.read(database, person, team)
  |> result.map_error(refusal)
}

pub fn put_team_profile(
  database: pog.Connection,
  person person: String,
  team team: String,
  name name: String,
  mark mark: String,
) -> Result(TeamProfile, Refusal) {
  team_profile_postgres.save(database, person, team, name, mark)
  |> result.map_error(refusal)
}

/// Whether a person may create a team.
pub type TeamCreation {
  Permitted
  NotPermitted
}

/// What a person may manage.
pub type Management {
  Management(
    team_creation: TeamCreation,
    /// Names without `team/`, sorted.
    teams: List(String),
  )
}

/// A change that was written now, or was already written.
pub type Outcome {
  Done
  Repeated
}

/// Why nothing was done or permitted. Every error is a no.
pub type Refusal {
  /// A value refused before it reached a table. The field is named.
  Invalid(field: String)
  /// No such scope, or not a member of it. Never tell which of the two.
  NotFound
  /// The person belongs to the scope, but their role does not allow the step.
  Denied
  TeamExists
  /// Somebody changed the role after the caller saw it.
  RoleChanged
  /// Nobody could appoint the next one.
  LastAdministrator
  AdministratorExists
  /// Unknown or not stored: no permission. The same call may be sent again.
  TryAgain
  Failed(detail: String)
}

/// Other packages only pass it on.
pub type Store =
  route.Store

/// The roles and the owners of conversations in the database of the hub.
pub fn postgres(database: pog.Connection) -> Store {
  route.Pool(database)
}

/// The same store inside the transaction of the caller; roll back on `Error`.
pub fn in_transaction(transaction: pog.Connection) -> Store {
  route.Within(transaction)
}

/// Only `Ok(Nil)` permits the step.
pub fn check(
  store: Store,
  person person: String,
  action action: Action,
  scope scope: String,
) -> Result(Nil, Refusal) {
  check_right_handler.handle(
    route.connection(store),
    check_right_handler.Command(
      person:,
      action: action_to_domain(action),
      scope:,
    ),
  )
  |> result.map_error(refusal)
}

/// Holds the company lock until the caller's read-committed transaction ends.
pub fn check_locked(
  transaction: pog.Connection,
  person person: String,
  action action: Action,
  scope scope: String,
) -> Result(Nil, Refusal) {
  use presence <- result.try(
    shared.lock(transaction, domain.Company) |> result.map_error(refusal),
  )
  case presence {
    domain.Missing -> Error(NotFound)
    domain.Exists ->
      check(in_transaction(transaction), person:, action:, scope:)
  }
}

/// Fail fast on the company lock when the caller already holds other locks.
pub const try_hold_roles = shared.try_hold_roles

/// `Ok(Nil)` for the lead of `company`, `Denied` for everybody else.
pub fn require_administrator(
  store: Store,
  person person: String,
) -> Result(Nil, Refusal) {
  require_administrator_handler.handle(route.connection(store), person)
  |> result.map_error(refusal)
}

/// Every scope where the person may do this: own, company, teams by name.
pub fn scopes(
  store: Store,
  person person: String,
  action action: Action,
) -> Result(List(String), Refusal) {
  list_scopes_handler.handle(
    route.connection(store),
    list_scopes_handler.Command(person:, action: action_to_domain(action)),
  )
  |> result.map(list.map(_, domain.scope_to_text))
  |> result.map_error(refusal)
}

/// Checks no right: only the installation itself may call it.
pub fn scope_exists(
  store: Store,
  scope scope: String,
) -> Result(Bool, Refusal) {
  find_scope_handler.handle(route.connection(store), scope)
  |> result.map_error(refusal)
}

/// Teams whose roles the person may change, and whether they may create one.
pub fn management(
  store: Store,
  person person: String,
) -> Result(Management, Refusal) {
  list_managed_handler.handle(
    route.connection(store),
    list_managed_handler.Command(person:),
  )
  |> result.map(fn(managed) {
    Management(
      team_creation: case managed.team_creation {
        list_managed_handler.Permitted -> Permitted
        list_managed_handler.NotPermitted -> NotPermitted
      },
      teams: names(managed.teams),
    )
  })
  |> result.map_error(refusal)
}

fn names(teams: List(domain.Scope)) -> List(String) {
  use scope <- list.filter_map(teams)
  case scope {
    domain.Team(name:) -> Ok(name)
    domain.Personal(_) | domain.Company -> Error(Nil)
  }
}

pub type Review {
  Review(company: Bool, operates: Bool, administers: Bool, teams: List(String))
}

pub fn review(store: Store, person person: String) -> Result(Review, Refusal) {
  let command = list_managed_handler.Command(person:)
  list_managed_handler.review(route.connection(store), command)
  |> result.map(fn(r) {
    Review(r.company, r.operates, r.administers, names(r.teams))
  })
  |> result.map_error(refusal)
}

/// An administrator creates `team/<team>`. It starts empty, also for them.
pub fn create_team(
  store: Store,
  team team: String,
  person person: String,
) -> Result(Outcome, Refusal) {
  create_team_handler.handle(store, create_team_handler.Command(team:, person:))
  |> result.map(outcome)
  |> result.map_error(refusal)
}

/// Gives, changes or, with `None`, takes a role; `seen` is the last change seen.
pub fn change_role(
  store: Store,
  scope scope: String,
  member member: String,
  role role: Option(Role),
  seen seen: Int,
  person person: String,
) -> Result(Outcome, Refusal) {
  change_role_handler.handle(
    store,
    change_role_handler.Command(
      scope:,
      member:,
      role: option.map(role, role_to_domain),
      seen:,
      person:,
    ),
  )
  |> result.map(outcome)
  |> result.map_error(refusal)
}

/// Every change of the roles in a scope, for who may change or audit them.
pub fn list_roles(
  store: Store,
  scope scope: String,
  person person: String,
) -> Result(List(RoleChange), Refusal) {
  list_roles_handler.handle(
    route.connection(store),
    list_roles_handler.Command(scope:, person:),
  )
  |> result.map(
    list.map(_, fn(change) {
      RoleChange(
        member: change.member,
        number: change.number,
        role: option.map(change.role, role),
        changed_by: change.changed_by,
        changed_at: change.changed_at,
      )
    }),
  )
  |> result.map_error(refusal)
}

/// Only while there is no administrator. Checks no right: installation only.
pub fn first_administrator(
  store: Store,
  person person: String,
) -> Result(Outcome, Refusal) {
  first_administrator_handler.handle(store, person, domain.First)
  |> result.map(outcome)
  |> result.map_error(refusal)
}

pub fn emergency_administrator(
  store: Store,
  person person: String,
) -> Result(Outcome, Refusal) {
  first_administrator_handler.handle(store, person, domain.Beside)
  |> result.map(outcome)
  |> result.map_error(refusal)
}

/// The session in which the person goes on under this name. When they have none,
/// it is started with the id `new_id`. `NotFound`: that id is somebody else's.
pub fn open_session(
  store: Store,
  person person: String,
  name name: String,
  new_id new_id: String,
) -> Result(String, Refusal) {
  open_session_handler.handle(
    route.connection(store),
    open_session_handler.Command(person:, name:, new_id:, team: None),
  )
  |> result.map_error(refusal)
}

/// The session that the person has under this name.
pub fn find_session(
  store: Store,
  person person: String,
  name name: String,
) -> Result(String, Refusal) {
  finding.handle(
    route.connection(store),
    finding.Command(person:, name:, team: None),
  )
  |> result.map_error(refusal)
}

/// As `open_session`, for a conversation with the agent of the team `team`.
/// It is private to the person. This checks no role: the caller does.
pub fn open_team_session(
  store: Store,
  person person: String,
  team team: String,
  name name: String,
  new_id new_id: String,
) -> Result(String, Refusal) {
  open_session_handler.handle(
    route.connection(store),
    open_session_handler.Command(person:, name:, new_id:, team: Some(team)),
  )
  |> result.map_error(refusal)
}

/// The conversation of the person with the agent of this team under this name.
pub fn find_team_session(
  store: Store,
  person person: String,
  team team: String,
  name name: String,
) -> Result(String, Refusal) {
  finding.handle(
    route.connection(store),
    finding.Command(person:, name:, team: Some(team)),
  )
  |> result.map_error(refusal)
}

/// What decides whether work may go on in a session; unstarted: `otherwise`.
pub fn session_right(
  store: Store,
  session_id session_id: String,
  otherwise otherwise: String,
) -> Result(SessionRight, Refusal) {
  find_owner_handler.right(route.connection(store), session_id, otherwise)
  |> result.map(fn(found) {
    let #(right, scopes) = found
    SessionRight(
      person: right.person,
      team: right.team,
      scopes: list.map(scopes, domain.scope_to_text),
    )
  })
  |> result.map_error(refusal)
}

/// Whose conversation it is, by the id of the session and not by its name.
pub fn session_owner(
  store: Store,
  session_id session_id: String,
) -> Result(String, Refusal) {
  find_owner_handler.handle(route.connection(store), session_id)
  |> result.map_error(refusal)
}

/// Which conversations a person has, and everybody's. No role is checked.
pub const sessions_of_person = list_sessions.of_person

/// The conversations of one person in this exact team scope. Checks no role.
pub const sessions_of_team = list_sessions.of_team

pub const sessions_of_all = list_sessions.of_all

pub const session_addresses = list_sessions.addresses

/// Matching team conversations and their owners. Grants no right to read them.
pub const named_team_sessions = list_sessions.named_team_sessions

/// Its owner's name for a conversation, `None` without an owner.
pub fn session_name(
  database: pog.Connection,
  session_id session_id: String,
) -> Result(Option(String), Refusal) {
  find_owner_postgres.find_name(database, session_id)
  |> result.map_error(refusal)
}

/// Owner and id of every conversation of the team. Checks no right: for records.
pub fn team_sessions(
  database: pog.Connection,
  scope scope: String,
) -> Result(List(#(String, String)), Refusal) {
  find_owner_postgres.team_sessions(database, scope)
  |> result.map_error(refusal)
}

/// Takes every role, even the last administrator's. Checks no right.
pub fn remove_person(
  store: Store,
  member member: String,
  by by: String,
) -> Result(Nil, Refusal) {
  remove_person_handler.handle(
    store,
    remove_person_handler.Command(member:, by:),
  )
  |> result.map_error(refusal)
}

/// As `remove_person`, asked by the administrator `by`, who stays one.
pub fn shut_out(
  store: Store,
  member member: String,
  by by: String,
) -> Result(Nil, Refusal) {
  shut_out_handler.handle(store, shut_out_handler.Command(member:, by:))
  |> result.map_error(refusal)
}

/// For the installation only, without a check: current roles and lowering them.
pub const current_roles = restore_roles.current

/// Never grants or raises a role. Runs in the given transaction.
pub const limit_roles_in = restore_roles.limit

/// A role that company directory groups give in `team/<name>` or `company`.
pub type Grant {
  Grant(scope: String, role: Role)
}

/// What a company directory says about a person.
pub type Directory {
  /// These roles. Another role that the directory gave before is taken away;
  /// one that somebody else gave stays.
  Wants(List(Grant))
  /// They left the company: every role goes.
  Gone
}

/// Installation only, unchecked: whose roles are not what the directory says,
/// those who lose one first. `write` changes them in the caller's transaction. It
/// locks `company` if there are any or one is `Gone`: lock people before.
pub fn follow_directory_in(
  transaction: pog.Connection,
  said: List(#(String, Directory)),
  write write: Bool,
) -> Result(List(String), Refusal) {
  use said <- result.try({
    use #(member, directory) <- list.try_map(said)
    use roles <- result.map(case directory {
      Gone -> Ok(rules.Gone)
      Wants(grants) -> list.try_map(grants, held) |> result.map(rules.Wants)
    })
    #(member, roles)
  })
  follow_directory.follow(transaction, said, write:)
  |> result.map_error(refusal)
}

/// Whether a company directory may give this role in a team or in `company`.
pub fn can_be_given(grant: Grant) -> Bool {
  result.is_ok(held(grant))
}

fn held(grant: Grant) -> Result(domain.Held, Refusal) {
  let role = role_to_domain(grant.role)
  case domain.scope_from_text(grant.scope) {
    Error(_) | Ok(domain.Personal(_)) -> Error(Invalid("scope"))
    Ok(domain.Team(_) as scope) | Ok(domain.Company as scope) ->
      domain.check_role(scope, Some(role))
      |> result.replace(domain.Held(scope, role))
      |> result.map_error(refused)
  }
}

fn action_to_domain(action: Action) -> domain.Action {
  case action {
    Use -> domain.Use
    Write -> domain.Write
    Publish -> domain.Publish
  }
}

fn role_to_domain(role: Role) -> domain.Role {
  case role {
    Member -> domain.Member
    Lead -> domain.Lead
    Auditor -> domain.Auditor
    Operator -> domain.Operator
  }
}

fn role(role: domain.Role) -> Role {
  case role {
    domain.Member -> Member
    domain.Lead -> Lead
    domain.Auditor -> Auditor
    domain.Operator -> Operator
  }
}

fn outcome(outcome: domain.Outcome) -> Outcome {
  case outcome {
    domain.Done -> Done
    domain.Repeated -> Repeated
  }
}

fn refusal(error: ports.StoreError) -> Refusal {
  case error {
    ports.Refused(refusal) -> refused(refusal)
    ports.StoreUnavailable -> TryAgain
    ports.StoreDefect(detail:) -> Failed(detail:)
  }
}

fn refused(refusal: domain.Refusal) -> Refusal {
  case refusal {
    domain.Invalid(field:) -> Invalid(field:)
    domain.NotFound -> NotFound
    domain.Denied -> Denied
    domain.TeamExists -> TeamExists
    domain.RoleChanged -> RoleChanged
    domain.LastAdministrator -> LastAdministrator
    domain.AdministratorExists -> AdministratorExists
  }
}

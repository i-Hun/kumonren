//// Rules of the module: which role allows what. Pure, without a database.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

/// Where records and people belong together. Its text form is the `scope` of
/// the registry and of the skills.
pub type Scope {
  Personal(person: String)
  Team(name: String)
  /// The whole installation.
  Company
}

/// What a role allows is in `may`.
pub type Role {
  Member
  /// In `Company` this is an administrator.
  Lead
}

/// The public file says what each one includes.
pub type Action {
  Use
  Write
  Publish
}

/// A role that a person has now.
pub type Held {
  Held(scope: Scope, role: Role)
}

/// The last change of the role of one person in one scope. `role` is `None`
/// after it was taken away.
pub type Change {
  Change(number: Int, role: Option(Role), changed_by: String)
}

/// A change that was written now, or was already written.
pub type Outcome {
  Done
  Repeated
}

/// Why a rule says no. The public file says when each one comes.
pub type Refusal {
  Invalid(field: String)
  NotFound
  Denied
  TeamExists
  RoleChanged
  LastAdministrator
  AdministratorExists
}

/// How a person stands to a scope.
type Standing {
  Owner
  Has(Role)
  /// Everyone who is signed in belongs to the company.
  Colleague
  Outside
}

const person_limit = 100

const person_characters =
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_"

const session_limit = 64

const team_limit = 63

const team_characters = "abcdefghijklmnopqrstuvwxyz0123456789-"

/// 1..100 characters from `A-Za-z0-9-_`. No slash: `personal/a/b` could then
/// belong to two people.
pub fn check_person(value: String, field: String) -> Result(Nil, Refusal) {
  check(value, field, person_characters, person_limit)
}

/// The rule of `sessions` for an id.
pub fn check_session(value: String, field: String) -> Result(Nil, Refusal) {
  check(value, field, person_characters, session_limit)
}

/// 1 to 63 lower-case letters, digits and `-`.
pub fn team(name: String) -> Result(Scope, Refusal) {
  check(name, "team", team_characters, team_limit)
  |> result.replace(Team(name))
}

fn check(
  value: String,
  field: String,
  characters: String,
  limit: Int,
) -> Result(Nil, Refusal) {
  let given = string.to_graphemes(value)
  case
    value != ""
    && list.length(given) <= limit
    && list.all(given, string.contains(characters, _))
  {
    True -> Ok(Nil)
    False -> Error(Invalid(field:))
  }
}

/// The text that the registry and the skills keep as owner.
pub fn scope_to_text(scope: Scope) -> String {
  case scope {
    Personal(person:) -> "personal/" <> person
    Team(name:) -> "team/" <> name
    Company -> "company"
  }
}

/// A text that names no possible scope is like a scope that does not exist.
pub fn scope_from_text(text: String) -> Result(Scope, Refusal) {
  let scope = case text {
    "company" -> Ok(Company)
    "team/" <> name -> team(name)
    "personal/" <> person ->
      check_person(person, "scope") |> result.replace(Personal(person))
    _ -> Error(NotFound)
  }
  result.replace_error(scope, NotFound)
}

/// The word in the database.
pub fn role_to_text(role: Role) -> String {
  case role {
    Member -> "member"
    Lead -> "lead"
  }
}

/// A stored text that names no role.
pub type UnknownRole {
  UnknownRole(text: String)
}

/// The word has to be exactly one that `role_to_text` writes.
pub fn role_from_text(text: String) -> Result(Role, UnknownRole) {
  case text {
    "member" -> Ok(Member)
    "lead" -> Ok(Lead)
    _ -> Error(UnknownRole(text))
  }
}

fn standing(person: String, held: List(Held), scope: Scope) -> Standing {
  case scope, role_in(held, scope) {
    Personal(person: owner), _ if owner == person -> Owner
    Personal(_), _ -> Outside
    Company, None -> Colleague
    Team(_), None -> Outside
    Team(_), Some(role) | Company, Some(role) -> Has(role)
  }
}

fn role_in(held: List(Held), scope: Scope) -> Option(Role) {
  list.find(held, fn(held) { held.scope == scope })
  |> result.map(fn(held) { held.role })
  |> option.from_result
}

/// The whole table of rights. The compiler refuses a role or an action that is
/// not listed here.
fn may(standing: Standing, action: Action) -> Bool {
  case standing, action {
    Owner, Use | Owner, Write | Owner, Publish -> True
    Has(Lead), Use | Has(Lead), Write | Has(Lead), Publish -> True
    Has(Member), Use | Has(Member), Write -> True
    Has(Member), Publish -> False
    Colleague, Use -> True
    Colleague, Write | Colleague, Publish -> False
    Outside, Use | Outside, Write | Outside, Publish -> False
  }
}

/// `NotFound` when the person may not even use the scope, `Denied` when only
/// this action is not theirs.
pub fn allows(
  person: String,
  held: List(Held),
  scope: Scope,
  action: Action,
) -> Result(Nil, Refusal) {
  let standing = standing(person, held, scope)
  // Whoever may not even use a scope does not learn that it exists.
  use <- bool.guard(when: !may(standing, Use), return: Error(NotFound))
  use <- bool.guard(when: !may(standing, action), return: Error(Denied))
  Ok(Nil)
}

/// The own scope first, then the company, then the teams by name.
pub fn scopes(person: String, held: List(Held), action: Action) -> List(Scope) {
  let teams =
    list.filter_map(held, fn(held) {
      case held.scope {
        Team(name:) -> Ok(name)
        Personal(_) | Company -> Error(Nil)
      }
    })
    |> list.sort(string.compare)
    |> list.map(Team)
  [Personal(person), Company, ..teams]
  |> list.filter(fn(scope) { may(standing(person, held, scope), action) })
}

/// Whether there is such a scope.
pub type Presence {
  Exists
  Missing
}

/// Who may change and see the roles in a scope: its lead, and for a team also
/// an administrator.
pub fn manages(
  held: List(Held),
  scope: Scope,
  presence presence: Presence,
) -> Result(Nil, Refusal) {
  let administrator = is_administrator(held)
  case scope {
    // Nobody shares their own scope with other people.
    Personal(_) -> Error(NotFound)
    Team(_) | Company if presence == Missing -> Error(NotFound)
    Team(_) ->
      case role_in(held, scope) {
        Some(Lead) -> Ok(Nil)
        Some(Member) if administrator -> Ok(Nil)
        Some(Member) -> Error(Denied)
        None if administrator -> Ok(Nil)
        None -> Error(NotFound)
      }
    Company ->
      case role_in(held, scope) {
        Some(Lead) -> Ok(Nil)
        Some(Member) | None -> Error(Denied)
      }
  }
}

/// Creates teams, appoints administrators and decides who enters.
pub fn administers(held: List(Held)) -> Result(Nil, Refusal) {
  case is_administrator(held) {
    True -> Ok(Nil)
    False -> Error(Denied)
  }
}

fn is_administrator(held: List(Held)) -> Bool {
  role_in(held, Company) == Some(Lead)
}

/// A company has administrators and no members: everyone belongs to it.
pub fn check_role(scope: Scope, role: Option(Role)) -> Result(Nil, Refusal) {
  case role {
    None | Some(Lead) -> Ok(Nil)
    Some(Member) ->
      case scope {
        Company -> Error(Invalid(field: "role"))
        Personal(_) | Team(_) -> Ok(Nil)
      }
  }
}

/// `seen` is the number of the last change that the person saw, 0 when there
/// was none: a late repeat must not give back what somebody took away since.
pub fn change(
  last: Option(Change),
  role role: Option(Role),
  seen seen: Int,
  person person: String,
) -> Result(Outcome, Refusal) {
  let last = option.unwrap(last, Change(number: 0, role: None, changed_by: ""))
  let same = last.role == role
  // The same person sends the same change again after a lost answer.
  let repeated = last.number == seen + 1 && last.changed_by == person
  use <- bool.guard(
    when: same && { repeated || last.number == seen },
    return: Ok(Repeated),
  )
  case last.number == seen {
    True -> Ok(Done)
    False -> Error(RoleChanged)
  }
}

/// Without an administrator nobody could appoint the next one.
pub fn keeps_administrator(
  administrators: List(String),
  scope: Scope,
  member: String,
  role: Option(Role),
) -> Result(Nil, Refusal) {
  case scope {
    Personal(_) | Team(_) -> Ok(Nil)
    Company ->
      case role {
        Some(Lead) | Some(Member) -> Ok(Nil)
        None if administrators == [member] -> Error(LastAdministrator)
        None -> Ok(Nil)
      }
  }
}

/// `Done` when this person has to be appointed.
pub fn first_administrator(
  administrators: List(String),
  person: String,
) -> Result(Outcome, Refusal) {
  case administrators, list.contains(administrators, person) {
    [], _ -> Ok(Done)
    _, True -> Ok(Repeated)
    _, False -> Error(AdministratorExists)
  }
}

/// What a company directory wants of the role of one person in one scope now.
pub type Now {
  Now(scope: Scope, role: Option(Role), changed_by: String, number: Int)
}

/// What a company directory says about the roles of a person.
pub type Directory {
  /// These roles, and no other that the directory gave before.
  Wants(List(Held))
  /// The person left the company: every role goes.
  Gone
}

/// One change to write: the number that it gets in the log of its scope.
pub type RoleWrite {
  RoleWrite(scope: Scope, role: Option(Role), number: Int)
}

/// `by` is who the record names for the directory. Of two roles in one scope the
/// higher one counts. A role that the directory did not give stays until it
/// wants a higher one there: it does not lower a lead whom a person appointed. The last administrator stays in any case.
pub fn follow(
  now: List(Now),
  directory: Directory,
  member member: String,
  administrators administrators: List(String),
  by by: String,
) -> List(RoleWrite) {
  let wanted = case directory {
    Wants(wanted) -> highest(wanted)
    Gone -> []
  }
  let kept = fn(scope, role) {
    keeps_administrator(administrators, scope, member, role) != Ok(Nil)
  }
  let given =
    list.filter_map(wanted, fn(held) {
      let #(scope, role) = held
      let last = list.find(now, fn(now) { now.scope == scope })
      case last {
        Ok(Now(role: Some(current), ..)) if current == role -> Error(Nil)
        Ok(Now(role: Some(Lead), changed_by:, ..)) if changed_by != by ->
          Error(Nil)
        Ok(Now(number:, ..)) -> Ok(RoleWrite(scope, Some(role), number + 1))
        Error(Nil) -> Ok(RoleWrite(scope, Some(role), 1))
      }
    })
  let taken =
    list.filter_map(now, fn(now) {
      let unwanted =
        now.role != None
        && !list.any(wanted, fn(held) { held.0 == now.scope })
        && { directory == Gone || now.changed_by == by }
      case unwanted && !kept(now.scope, None) {
        True -> Ok(RoleWrite(now.scope, None, now.number + 1))
        False -> Error(Nil)
      }
    })
  list.append(given, taken)
}

fn highest(wanted: List(Held)) -> List(#(Scope, Role)) {
  list.map(wanted, fn(held) { held.scope })
  |> list.unique
  |> list.map(fn(scope) {
    case list.contains(wanted, Held(scope, Lead)) {
      True -> #(scope, Lead)
      False -> #(scope, Member)
    }
  })
}

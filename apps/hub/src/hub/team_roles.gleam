//// Team roles as a person manages them through the public API.
//// `packages/rights` alone decides who may see and change them: the signed-in
//// person is passed on as the actor, and whoever may neither manage a team nor
//// audit the company gets the answer of a team that does not exist.

import api_keys
import audit
import gleam/bool
import gleam/dict.{type Dict}
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/order
import gleam/result
import gleam/string
import gleam/time/timestamp.{type Timestamp}
import hub/context.{type Context}
import hub/record
import people.{type Person}
import rights
import storage
import team_members
import wisp

/// `seen` is the number of the last change of this person, for the form.
pub type Member {
  Member(id: String, name: String, role: rights.Role, seen: Int)
}

/// An active person without a role in the team.
pub type Candidate {
  Candidate(id: String, name: String, seen: Int)
}

/// Somebody whom the work of a team may name. Only a `current` one can be given
/// a card.
pub type Colleague {
  Colleague(id: String, name: String, current: Bool)
}

/// A role that was given or changed. `role` is `None` when it was taken away.
/// `by` and `member` are names, empty for somebody who is gone. `by` is the code
/// of `rights` only when `by_person` is false.
pub type Change {
  Change(
    at: Timestamp,
    by: String,
    by_person: Bool,
    member: String,
    role: Option(rights.Role),
  )
}

/// The people of a team, whom it may add, and every change so far. An auditor
/// sees all of it and may change nothing.
pub type Roster {
  Roster(
    may_change: Bool,
    members: List(Member),
    candidates: List(Candidate),
    history: List(Change),
  )
}

/// Why the members of a team were not given.
pub type Unread {
  Hidden(rights.Refusal)
  Nameless(people.Refusal)
  /// The entry about the reading was not written, so nothing is told.
  NotRecorded
}

/// Why a member did not learn who else is in the team.
pub type Unknown {
  Team(team_members.Refusal)
  Names(people.Refusal)
}

/// Why a change of a role was not made.
pub type Unchanged {
  Rights(rights.Refusal)
  People(people.Refusal)
  /// Unknown, waiting, disabled or has to sign in first.
  NotActive
  Database(storage.Failure)
}

/// The teams that the person may manage, and whether they may create one.
pub fn management(
  context: Context,
  person: Person,
) -> Result(rights.Management, rights.Refusal) {
  rights.management(rights.postgres(context.database), person: person.id)
}

/// The new team starts empty, also for its creator.
pub fn create(
  context: Context,
  person: Person,
  name: String,
) -> Result(Nil, rights.Refusal) {
  rights.create_team(
    rights.postgres(context.database),
    team: name,
    person: person.id,
  )
  |> result.replace(Nil)
}

/// The reading is recorded, a refused one too.
pub fn read(
  context: Context,
  person: Person,
  name: String,
) -> Result(Roster, Unread) {
  // The roles come first: nobody's name is read for whoever may not see them.
  case
    rights.list_roles(
      rights.postgres(context.database),
      scope: "team/" <> name,
      person: person.id,
    )
  {
    Error(refusal) -> {
      record_refusal(context, person, "team.read", refusal)
      Error(Hidden(refusal))
    }
    Ok(changes) -> {
      // Nothing is given before the entry is written.
      let entry = entry(person, "team.read", "team/" <> name, audit.Allowed)
      use managed <- result.try(
        management(context, person) |> result.map_error(Hidden),
      )
      let may_change = list.contains(managed.teams, name)
      case context.record(entry), people.everybody(context.people) {
        Ok(Nil), Ok(everybody) -> Ok(roster(changes, everybody, may_change))
        Ok(Nil), Error(refusal) -> Error(Nameless(refusal))
        Error(failure), _ -> {
          wisp.log_error("access not recorded: " <> string.inspect(failure))
          Error(NotRecorded)
        }
      }
    }
  }
}

/// Who is and who was in the team, by name, for a member of it. Whoever is gone
/// from the installation is left out.
pub fn colleagues(
  context: Context,
  person: Person,
  team: String,
) -> Result(List(Colleague), Unknown) {
  use members <- result.try(
    team_members.read(context.database, team:, reader: person.id)
    |> result.map_error(Team),
  )
  use everybody <- result.map(
    people.everybody(context.people) |> result.map_error(Names),
  )
  // An outsider's name must not affect what the team sees on its board.
  let names =
    with_local(everybody)
    |> dict.take(list.map(members, fn(member) { member.person }))
    |> display_names
  list.filter_map(members, fn(member) {
    let team_members.Member(person: id, current:) = member
    dict.get(names, id) |> result.map(Colleague(id:, name: _, current:))
  })
  |> list.sort(fn(a, b) { string.compare(a.name, b.name) })
}

/// `seen` is the number of the last change of this person that the caller was
/// shown: a change on top of a newer one is refused.
pub fn change(
  context: Context,
  person: Person,
  name: String,
  member: String,
  role: Option(rights.Role),
  seen: Int,
) -> Result(Nil, Unchanged) {
  let changed = apply(context, person, name, member, role, seen)
  case changed {
    // The change ran in the transaction of this request, which is gone.
    Error(Rights(refusal)) ->
      record_refusal(context, person, "role.changed", refusal)
    Ok(Nil) | Error(People(_)) | Error(NotActive) | Error(Database(_)) -> Nil
  }
  changed
}

/// The name in the path is the text of the caller and is not kept.
fn record_refusal(
  context: Context,
  person: Person,
  action: String,
  refusal: rights.Refusal,
) -> Nil {
  case refusal {
    rights.NotFound | rights.Denied | rights.Invalid(_) ->
      record.keep(context, entry(person, action, "team", audit.Denied))
    rights.TeamExists
    | rights.RoleChanged
    | rights.LastAdministrator
    | rights.AdministratorExists
    | rights.TryAgain
    | rights.Failed(_) -> Nil
  }
}

fn entry(
  person: Person,
  action: String,
  target: String,
  outcome: audit.Outcome,
) -> audit.Action {
  record.action(audit.Person(person.id), None, action, target, outcome)
}

fn roster(
  changes: List(rights.RoleChange),
  everybody: List(people.Listed),
  may_change: Bool,
) -> Roster {
  let known = with_local(everybody)
  let names = display_names(known)
  let called = fn(id) {
    case dict.get(names, id), api_keys.key_of_principal(id) {
      Ok(name), _ -> name
      Error(Nil), Ok(_) -> "A key for programs"
      Error(Nil), Error(_) -> ""
    }
  }
  // The changes come by member and number, so the last one of a member stays.
  let last =
    changes
    |> list.map(fn(change) { #(change.member, change) })
    |> dict.from_list
  // The principal of a key is no person whom a lead could let in again. Their
  // keys are on a page of their own.
  let members =
    dict.values(last)
    |> list.filter(fn(change) {
      result.is_error(api_keys.key_of_principal(change.member))
    })
    |> list.filter_map(fn(change) {
      case change.role {
        Some(role) ->
          Ok(Member(
            id: change.member,
            name: dict.get(known, change.member)
              |> result.map(label)
              |> result.unwrap(""),
            role:,
            seen: change.number,
          ))
        None -> Error(Nil)
      }
    })
    |> list.sort(fn(a, b) { string.compare(a.name, b.name) })
  let candidates =
    list.filter_map(everybody, fn(listed) {
      let id = listed.person.id
      let #(seen, role) = case dict.get(last, id) {
        Ok(change) -> #(change.number, change.role)
        Error(Nil) -> #(0, None)
      }
      case listed.status == people.Active && role == None {
        True -> Ok(Candidate(id:, name: label(listed.person), seen:))
        False -> Error(Nil)
      }
    })
  let history =
    changes
    |> list.sort(fn(a, b) {
      timestamp.compare(a.changed_at, b.changed_at)
      |> order.break_tie(int.compare(a.number, b.number))
    })
    |> list.map(fn(change) {
      let #(by, by_person) = case change.changed_by {
        "installation" | "directory" | "emergency" -> #(
          change.changed_by,
          False,
        )
        id -> #(called(id), True)
      }
      Change(
        at: change.changed_at,
        by:,
        by_person:,
        member: called(change.member),
        role: change.role,
      )
    })
  Roster(may_change:, members:, candidates:, history:)
}

/// When granting or reviewing authority, a chosen name alone is never enough.
pub fn label(person: Person) -> String {
  person.name <> " (" <> string.slice(person.id, 0, 8) <> ")"
}

pub fn grant_names(everybody: List(people.Listed)) -> Dict(String, String) {
  list.fold(everybody, dict.new(), fn(names, one) {
    dict.insert(names, one.person.id, label(one.person))
  })
}

/// Ordinary displays distinguish only people who share a name.
pub fn names(everybody: List(people.Listed)) -> Dict(String, String) {
  display_names(by_id(everybody))
}

fn display_names(known: Dict(String, Person)) -> Dict(String, String) {
  let same = fn(name) { string.lowercase(string.trim(name)) }
  let times =
    dict.fold(known, dict.new(), fn(times, _, person) {
      use before <- dict.upsert(times, same(person.name))
      option.unwrap(before, 0) + 1
    })
  dict.map_values(known, fn(_, person) {
    case dict.get(times, same(person.name)) {
      Ok(1) -> person.name
      _ -> label(person)
    }
  })
}

fn by_id(everybody: List(people.Listed)) -> Dict(String, Person) {
  list.fold(everybody, dict.new(), fn(known, one) {
    dict.insert(known, one.person.id, one.person)
  })
}

/// A person with a name out of `names`.
pub fn named(names: Dict(String, String), one: people.Listed) -> Json {
  let id = one.person.id
  json.object([
    #("id", json.string(id)),
    #("name", json.string(dict.get(names, id) |> result.unwrap(""))),
  ])
}

/// The local user may be in a team and is in no list of people.
fn with_local(everybody: List(people.Listed)) -> Dict(String, Person) {
  dict.insert(by_id(everybody), people.local_user.id, people.local_user)
}

/// The change and the check of the person in one transaction. The check comes
/// second: the change holds the lock that `disable` needs to take roles away, so
/// whoever is shut out meanwhile is seen here or loses the role afterwards.
fn apply(
  context: Context,
  person: Person,
  name: String,
  member: String,
  role: Option(rights.Role),
  seen: Int,
) -> Result(Nil, Unchanged) {
  use transaction <- storage.transaction(context.database, on_failure: Database)
  use _ <- result.try(
    rights.change_role(
      rights.in_transaction(transaction),
      scope: "team/" <> name,
      member:,
      role:,
      seen:,
      person: person.id,
    )
    |> result.map_error(Rights),
  )
  // A role may be taken away from anybody.
  use <- bool.guard(when: role == None, return: Ok(Nil))
  use active <- result.try(
    people.is_active(people.in_transaction(transaction), person_id: member)
    |> result.map_error(People),
  )
  case active {
    True -> Ok(Nil)
    False -> Error(NotActive)
  }
}

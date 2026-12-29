//// Records seen through the rights that people have now: `rights` gives the
//// scopes, the registry takes them. Both on a real PostgreSQL. `DATABASE_URL`
//// must point at a disposable database with every migration applied.

import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import pog
import registry.{Done, NotFound}
import registry/database
import rights

/// `eve` is the administrator during a test and not after it, so that the tests
/// of another module find the company as they expect it.
fn with_people(run: fn(pog.Connection) -> Nil) -> Nil {
  use database <- database.with_db
  let store = rights.postgres(database)
  let assert Ok(_) = rights.first_administrator(store, person: "eve")
  run(database)
  let assert Ok(Nil) =
    rights.remove_person(store, member: "eve", by: "installation")
  Nil
}

/// A team with people of its own.
type Team {
  Team(scope: String, lead: String, member: String, stranger: String)
}

fn new_team(database: pog.Connection) -> Team {
  let store = rights.postgres(database)
  let id = int.to_string(int.random(1_000_000_000))
  let team =
    Team(
      scope: "team/t-" <> id,
      lead: "ann-" <> id,
      member: "bob-" <> id,
      stranger: "joe-" <> id,
    )
  let assert Ok(_) = rights.create_team(store, team: "t-" <> id, person: "eve")
  role(database, team.scope, team.lead, Some(rights.Lead), 0)
  role(database, team.scope, team.member, Some(rights.Member), 0)
  team
}

fn role(
  database: pog.Connection,
  scope: String,
  member: String,
  role: Option(rights.Role),
  seen: Int,
) -> Nil {
  let assert Ok(rights.Done) =
    rights.change_role(
      rights.postgres(database),
      scope:,
      member:,
      role:,
      seen:,
      person: "eve",
    )
  Nil
}

fn skill(scope: String, name: String) -> registry.Record {
  registry.Record(scope:, kind: registry.Skill, name:)
}

/// Published, in use and with a draft.
fn stored(database: pog.Connection, scope: String) -> registry.Record {
  let store = registry.postgres(database)
  let record = skill(scope, "month-report")
  database.publish(store, record, 1, "a")
  let assert Ok(Done) = database.move(store, record, 1, 0, "ann")
  let assert Ok(Done) = database.start(store, record, 2, "b")
  record
}

/// The answers to every read of one record, each with the right that it needs.
fn reads(
  database: pog.Connection,
  person: String,
  record: registry.Record,
) -> List(Result(Nil, registry.Refusal)) {
  let store = registry.postgres(database)
  let use_it = may(database, person, rights.Use)
  let write = may(database, person, rights.Write)
  let production = registry.Labelled("production")
  [
    registry.read_version(store, scopes: use_it, record:, selector: production)
      |> forget,
    registry.read_version(
      store,
      scopes: write,
      record:,
      selector: registry.Numbered(2),
    )
      |> forget,
    registry.read_history(store, scopes: write, record:) |> forget,
  ]
}

fn writes(
  database: pog.Connection,
  person: String,
  record: registry.Record,
) -> List(Result(registry.Outcome, registry.Refusal)) {
  let store = registry.postgres(database)
  let write = may(database, person, rights.Write)
  let publish = may(database, person, rights.Publish)
  let save = fn(version, seen) {
    registry.save_draft(
      store,
      scopes: write,
      record:,
      version:,
      body: "c",
      seen:,
      person:,
    )
  }
  let change = fn(scopes, step) {
    registry.change_state(
      store,
      scopes:,
      record:,
      version: 2,
      sha256: database.digest("b"),
      step:,
      person:,
    )
  }
  [
    save(1, None),
    save(2, Some(database.digest("b"))),
    save(3, None),
    change(write, registry.Submit),
    change(publish, registry.Publish),
    change(publish, registry.Reject),
    registry.move_label(
      store,
      scopes: publish,
      record:,
      label: "production",
      version: 1,
      seen: 1,
      person:,
    ),
  ]
}

/// The scopes and names that the two lists show.
fn listed(database: pog.Connection, person: String) -> List(registry.Record) {
  let store = registry.postgres(database)
  let assert Ok(in_use) =
    registry.list_labelled(
      store,
      scopes: may(database, person, rights.Use),
      kind: registry.Skill,
      singles: [],
      label: "production",
    )
  let assert Ok(newest) =
    registry.list_newest(
      store,
      scopes: may(database, person, rights.Write),
      kind: registry.Skill,
    )
  list.append(in_use, newest) |> list.map(fn(found) { found.0 })
}

fn may(
  database: pog.Connection,
  person: String,
  action: rights.Action,
) -> List(String) {
  let assert Ok(scopes) =
    rights.scopes(rights.postgres(database), person:, action:)
  scopes
}

fn forget(result: Result(a, e)) -> Result(Nil, e) {
  case result {
    Ok(_) -> Ok(Nil)
    Error(error) -> Error(error)
  }
}

/// Every call gives the answer that a record nobody ever stored gives, also
/// one in a team that does not exist.
fn is_absent(
  database: pog.Connection,
  person: String,
  record: registry.Record,
) -> Nil {
  let answers = fn(record) {
    #(reads(database, person, record), writes(database, person, record))
  }
  let hidden = answers(record)
  assert list.unique(hidden.0) == [Error(NotFound)]
  assert list.unique(hidden.1) == [Error(NotFound)]
  assert hidden == answers(skill(record.scope, "never-stored"))
  assert hidden == answers(skill("team/no-such-team", "month-report"))
  assert !list.contains(listed(database, person), record)
}

pub fn people_outside_a_team_see_no_sign_of_its_records_test() -> Nil {
  use database <- with_people
  let team = new_team(database)
  let other = new_team(database)
  let record = stored(database, team.scope)
  let before = database.history(registry.postgres(database), record)
  // The administrator manages the roles and still sees nothing.
  use person <- list.each([
    team.stranger,
    "eve",
    other.lead,
    other.member,
  ])
  is_absent(database, person, record)
  assert database.history(registry.postgres(database), record) == before
}

pub fn a_role_opens_what_it_allows_test() -> Nil {
  use database <- with_people
  let team = new_team(database)
  let record = stored(database, team.scope)
  let seen = [Ok(Nil), Ok(Nil), Ok(Nil)]
  assert reads(database, team.member, record) == seen
  assert reads(database, team.lead, record) == seen
  assert list.filter(listed(database, team.member), fn(found) {
      found.scope == team.scope
    })
    == [record, record]
  // A member writes. Publishing and moving a label is for the lead.
  assert writes(database, team.member, record)
    == [
      Error(registry.WrongState(registry.Published)),
      Ok(Done),
      Error(registry.DraftExists(2)),
      Error(registry.TextChanged),
      Error(NotFound),
      Error(NotFound),
      Error(NotFound),
    ]
  assert list.drop(writes(database, team.lead, record), 4)
    == [
      Error(registry.TextChanged),
      Error(registry.TextChanged),
      Ok(registry.Repeated),
    ]
}

pub fn only_a_lead_brings_a_version_into_use_test() -> Nil {
  use database <- with_people
  let team = new_team(database)
  let store = registry.postgres(database)
  let record = stored(database, team.scope)
  let bring = fn(person) {
    let write = may(database, person, rights.Write)
    let publish = may(database, person, rights.Publish)
    let step = fn(scopes, step) {
      registry.change_state(
        store,
        scopes:,
        record:,
        version: 2,
        sha256: database.digest("b"),
        step:,
        person:,
      )
    }
    [
      step(write, registry.Submit),
      step(publish, registry.Publish),
      registry.move_label(
        store,
        scopes: publish,
        record:,
        label: "production",
        version: 2,
        seen: 1,
        person:,
      ),
    ]
  }
  assert bring(team.member) == [Ok(Done), Error(NotFound), Error(NotFound)]
  assert bring(team.lead) == [Ok(registry.Repeated), Ok(Done), Ok(Done)]
  assert database.moves(store, record) == [#(1, "ann"), #(2, team.lead)]
}

pub fn a_role_that_was_taken_away_hides_the_records_at_once_test() -> Nil {
  use database <- with_people
  let team = new_team(database)
  let record = stored(database, team.scope)
  assert reads(database, team.member, record) == [Ok(Nil), Ok(Nil), Ok(Nil)]
  role(database, team.scope, team.member, None, 1)
  is_absent(database, team.member, record)
  role(database, team.scope, team.lead, None, 1)
  is_absent(database, team.lead, record)
}

pub fn an_own_record_is_hidden_from_everyone_else_test() -> Nil {
  use database <- with_people
  let team = new_team(database)
  let record = stored(database, "personal/" <> team.lead)
  assert reads(database, team.lead, record) == [Ok(Nil), Ok(Nil), Ok(Nil)]
  use person <- list.each([team.member, team.stranger, "eve"])
  is_absent(database, person, record)
}

pub fn everyone_uses_a_record_of_the_company_and_sees_no_draft_test() -> Nil {
  use database <- with_people
  let team = new_team(database)
  // The company is one for all tests, so its record has a name of its own.
  let name = string.replace(team.scope, "team/", "")
  let record = skill("company", name)
  let store = registry.postgres(database)
  database.publish(store, record, 1, "a")
  let assert Ok(Done) = database.move(store, record, 1, 0, "eve")
  let assert Ok(Done) = database.start(store, record, 2, "b")
  assert reads(database, team.stranger, record)
    == [Ok(Nil), Error(NotFound), Error(NotFound)]
  assert list.unique(writes(database, team.stranger, record))
    == [Error(NotFound)]
  assert reads(database, "eve", record) == [Ok(Nil), Ok(Nil), Ok(Nil)]
}

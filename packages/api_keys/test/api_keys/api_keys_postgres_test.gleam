//// The module through its public file on a real PostgreSQL. `DATABASE_URL`
//// must point at a disposable database with every migration applied.

import api_keys.{type Created, type Key, type NotCreated, Key, Person, Team}
import api_keys/sql
import envoy
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import pog
import storage

fn with_db(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) = storage.pool(process.new_name("test_pool"), url, 4)
  let assert Ok(started) = pog.start(config)
  run(started.data)
  process.send_exit(started.pid)
}

fn fresh(prefix: String) -> String {
  prefix <> int.to_string(int.random(1_000_000_000))
}

fn create(
  database: pog.Connection,
  person_id: String,
  request_key: String,
  name: String,
) -> Result(Created, NotCreated) {
  use transaction <- storage.transaction(database, on_failure: fn(failure) {
    api_keys.CreateTrouble(api_keys.Failed(string.inspect(failure)))
  })
  api_keys.create(
    transaction,
    owner: Person(person_id),
    request_key:,
    name:,
    team: Some("ops"),
    agent: Some("team/ops/night"),
    seconds: 3600,
  )
}

fn created(database: pog.Connection, person_id: String) -> Created {
  let assert Ok(created) = create(database, person_id, fresh("r-"), "Night")
  created
}

fn key(created: Created, person_id: String) -> Key {
  Key(
    id: created.id,
    owner: Person(person_id),
    name: "Night",
    team: Some("ops"),
    agent: Some("team/ops/night"),
  )
}

fn age(database: pog.Connection, created: Created, seconds: Float) -> Nil {
  let assert Ok(returned) = sql.age_key(database, created.id, seconds)
  assert returned.count == 1
}

pub fn a_program_shows_the_secret_and_gets_its_key_test() -> Nil {
  use database <- with_db
  let person = fresh("p-")
  let created = created(database, person)
  assert api_keys.is_secret(created.secret)
  assert api_keys.admit(database, secret: created.secret)
    == Ok(key(created, person))
  assert api_keys.admit(database, secret: created.secret <> "x")
    == Error(api_keys.UnknownKey)
  // What the table and the list hold is no secret.
  let assert Ok(returned) = sql.read_row(database, created.id)
  let assert [row] = returned.rows
  assert !string.contains(row.content, created.secret)
  let assert Ok([listed]) = api_keys.of_owners(database, [Person(person)])
  assert listed.key == key(created, person)
  assert listed.expires_at == created.expires_at
  assert listed.expires_at - listed.created_at == 3600
  assert option.is_some(listed.used_at)
  assert listed.state == api_keys.Works
}

/// The first answer was lost, so nobody can have used its secret.
pub fn a_repeat_gives_the_same_key_a_new_secret_test() -> Nil {
  use database <- with_db
  let person = fresh("p-")
  let assert Ok(lost) = create(database, person, "r-1", "Night")
  let assert Ok(again) = create(database, person, "r-1", "Night")
  assert again.id == lost.id
  assert api_keys.admit(database, secret: lost.secret)
    == Error(api_keys.UnknownKey)
  assert create(database, person, "r-1", "Other")
    == Error(api_keys.RequestKeyReused)
  let assert Ok(_) = api_keys.admit(database, secret: again.secret)
  // A program has it now: a repeat must not take it away.
  assert create(database, person, "r-1", "Night")
    == Error(api_keys.RequestKeyReused)
  let assert Ok(_) = api_keys.admit(database, secret: again.secret)
  let assert Ok([_]) = api_keys.of_owners(database, [Person(person)])
  // The request keys of other people are their own.
  let assert Ok(_) = create(database, fresh("p-"), "r-1", "Other")
  Nil
}

pub fn the_caller_can_roll_back_a_new_key_test() -> Nil {
  use database <- with_db
  let person = fresh("p-")
  let assert Error(pog.TransactionRolledBack(created)) =
    pog.transaction(database, fn(transaction) {
      let assert Ok(created) =
        api_keys.create(
          transaction,
          owner: Person(person),
          request_key: "r",
          name: "Night",
          team: None,
          agent: None,
          seconds: 60,
        )
      Error(created)
    })
  assert api_keys.find(database, key_id: created.id) == Ok(None)
}

pub fn a_key_create_reports_a_database_defect_test() -> Nil {
  use database <- with_db
  assert create(database, "", "r", "Night")
    == Error(
      api_keys.CreateTrouble(api_keys.Failed(
        "constraint program_key_owner_check",
      )),
    )
}

pub fn a_key_ends_by_itself_test() -> Nil {
  use database <- with_db
  let person = fresh("p-")
  let created = created(database, person)
  let session = fresh("s-")
  assert api_keys.keep_session(
      database,
      session_id: session,
      key_id: created.id,
    )
    == Ok(Nil)
  age(database, created, 3590.0)
  let assert Ok(_) = api_keys.admit(database, secret: created.secret)
  assert api_keys.payer(database, session_id: session)
    == Ok(Some(api_keys.Payer(created.id, Person(person), api_keys.Works)))
  age(database, created, 11.0)
  assert api_keys.admit(database, secret: created.secret)
    == Error(api_keys.KeyExpired)
  assert state(database, created) == Some(api_keys.Expired)
  assert api_keys.payer(database, session_id: session)
    == Ok(Some(api_keys.Payer(created.id, Person(person), api_keys.Expired)))
  let assert Ok([listed]) = api_keys.of_owners(database, [Person(person)])
  assert listed.state == api_keys.Expired
}

fn state(database: pog.Connection, created: Created) -> Option(api_keys.State) {
  let assert Ok(found) = api_keys.find(database, key_id: created.id)
  option.map(found, fn(found) { found.1 })
}

pub fn a_revoked_key_opens_nothing_test() -> Nil {
  use database <- with_db
  let person = fresh("p-")
  let created = created(database, person)
  let revoke = fn(key_id) { api_keys.revoke(database, key_id:) }
  assert revoke("unknown") == Ok(None)
  let assert Ok(_) = api_keys.admit(database, secret: created.secret)
  assert revoke(created.id) == Ok(Some(api_keys.RevokedNow))
  assert revoke(created.id) == Ok(Some(api_keys.RevokedBefore))
  assert api_keys.admit(database, secret: created.secret)
    == Error(api_keys.KeyRevoked)
  assert state(database, created) == Some(api_keys.Revoked)
  assert api_keys.of_owners(database, [Person(person)]) == Ok([])
}

pub fn a_conversation_keeps_its_first_key_test() -> Nil {
  use database <- with_db
  let person = fresh("p-")
  let session = fresh("s-")
  assert api_keys.payer(database, session_id: session) == Ok(None)
  let first = created(database, person)
  let keep = fn(created: Created) {
    api_keys.keep_session(database, session_id: session, key_id: created.id)
  }
  assert keep(first) == Ok(Nil)
  assert keep(created(database, person)) == Ok(Nil)
  assert api_keys.payer(database, session_id: session)
    == Ok(Some(api_keys.Payer(first.id, Person(person), api_keys.Works)))
}

/// How many of a few more requests than a minute allows get through, all at the
/// same time and half of them with another key of the same person.
fn hurried(database: pog.Connection, person: String) -> Int {
  let answers = process.new_subject()
  let #(one, two) = #(created(database, person), created(database, person))
  list.each([one, two, one, two], fn(created) {
    process.spawn(fn() {
      list.repeat(Nil, api_keys.minute_limit / 4 + 5)
      |> list.each(fn(_) {
        process.send(answers, api_keys.admit(database, secret: created.secret))
      })
    })
  })
  let got =
    list.repeat(Nil, api_keys.minute_limit + 20)
    |> list.map(fn(_) {
      let assert Ok(answer) = process.receive(answers, within: 20_000)
      answer
    })
  assert list.all(got, fn(answer) {
    result.is_ok(answer) || answer == Error(api_keys.TooFast)
  })
  list.count(got, result.is_ok)
}

pub fn a_program_in_a_hurry_waits_for_the_next_minute_test() -> Nil {
  use database <- with_db
  let person = fresh("p-")
  // A new minute can begin during the first try, but not during both.
  let #(used, passed) = case hurried(database, person) {
    passed if passed == api_keys.minute_limit -> #(person, passed)
    _ -> {
      let other = fresh("p-")
      #(other, hurried(database, other))
    }
  }
  assert passed == api_keys.minute_limit
  let assert Ok(aged) = sql.age_minute(database, "person/" <> used)
  assert aged.count == 1
  let assert Ok(_) =
    api_keys.admit(database, secret: created(database, used).secret)
  Nil
}

/// Whoever found an old key could otherwise stop every program of its owner.
pub fn a_key_that_ended_takes_no_room_of_the_others_test() -> Nil {
  use database <- with_db
  let person = fresh("p-")
  let ended = created(database, person)
  let assert Ok(_) = api_keys.revoke(database, key_id: ended.id)
  list.repeat(Nil, 2 * api_keys.minute_limit + 1)
  |> list.each(fn(_) {
    assert api_keys.admit(database, secret: ended.secret)
      == Error(api_keys.KeyRevoked)
  })
  let assert Ok(_) =
    api_keys.admit(database, secret: created(database, person).secret)
  Nil
}

/// A key of a team is found by its team, and goes on without any person.
pub fn an_owner_loses_every_key_at_once_test() -> Nil {
  use database <- with_db
  let #(person, team) = #(fresh("p-"), fresh("t-"))
  let #(first, second) = #(created(database, person), created(database, person))
  let assert Ok(service) =
    pog.transaction(database, fn(transaction) {
      api_keys.create(
        transaction,
        owner: Team(team),
        request_key: "r",
        name: "Alerts",
        team: None,
        agent: None,
        seconds: 60,
      )
    })
  let assert Ok(ended) = api_keys.revoke_of(database, owner: Person(person))
  assert list.sort(ended, string.compare)
    == list.sort([first.id, second.id], string.compare)
  assert api_keys.revoke_of(database, owner: Person(person)) == Ok([])
  assert state(database, first) == Some(api_keys.Revoked)
  assert api_keys.of_owners(database, [Person(person)]) == Ok([])
  let assert Ok(key) = api_keys.admit(database, secret: service.secret)
  assert #(key.owner, key.team) == #(Team(team), Some(team))
  let assert Ok([listed]) =
    api_keys.of_owners(database, [Person(person), Team(team)])
  assert listed.key == key
  let assert Ok(all) = api_keys.of_everybody(database)
  assert list.contains(all, listed)
}

/// Without the lock of the owner several of them would see the last place.
pub fn keys_made_at_the_same_time_keep_the_limit_test() -> Nil {
  use database <- with_db
  let person = fresh("p-")
  let assert Ok(first) = create(database, person, "first", "Night")
  list.repeat(Nil, api_keys.owner_limit - 2)
  |> list.each(fn(_) { created(database, person) })
  let answers = process.new_subject()
  list.repeat(Nil, 6)
  |> list.each(fn(_) {
    process.spawn(fn() {
      process.send(answers, create(database, person, fresh("r-"), "Night"))
    })
  })
  let got =
    list.repeat(Nil, 6)
    |> list.map(fn(_) {
      let assert Ok(answer) = process.receive(answers, within: 20_000)
      answer
    })
  assert list.count(got, result.is_ok) == 1
  assert list.count(got, fn(answer) { answer == Error(api_keys.TooMany) }) == 5
  // Invalid input is still rejected before the limit. A repeat takes no room.
  assert create(database, person, fresh("r-"), " ")
    == Error(api_keys.InvalidName)
  let assert Ok(repeated) = create(database, person, "first", "Night")
  assert repeated.id == first.id
  // One that is gone makes room, and other people have their own.
  let assert Ok([listed, ..]) = api_keys.of_owners(database, [Person(person)])
  let assert Ok(_) = api_keys.revoke(database, key_id: listed.key.id)
  let assert Ok(_) = create(database, person, fresh("r-"), "Night")
  let assert Ok(_) = create(database, fresh("p-"), fresh("r-"), "Night")
  Nil
}

/// In a transaction that is taken back, because it ends the keys of every test.
pub fn after_a_restore_no_key_works_test() -> Nil {
  use database <- with_db
  let created = created(database, fresh("p-"))
  let assert Error(pog.TransactionRolledBack(found)) =
    pog.transaction(database, fn(transaction) {
      let assert Ok(ended) = api_keys.revoke_every(transaction)
      assert ended >= 1
      Error(state(transaction, created))
    })
  assert found == Some(api_keys.Revoked)
  assert state(database, created) == Some(api_keys.Works)
}

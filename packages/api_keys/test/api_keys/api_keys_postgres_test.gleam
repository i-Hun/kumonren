//// The module through its public file on a real PostgreSQL. `DATABASE_URL`
//// must point at a disposable database with every migration applied.

import api_keys.{type Created, type Key, type NotCreated, Key}
import api_keys/sql
import envoy
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{None, Some}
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
  db: pog.Connection,
  person_id: String,
  request_key: String,
  name: String,
) -> Result(Created, NotCreated) {
  use tx <- storage.transaction(db, on_failure: fn(failure) {
    api_keys.CreateTrouble(api_keys.Failed(string.inspect(failure)))
  })
  api_keys.create(
    tx,
    person_id:,
    request_key:,
    name:,
    team: Some("ops"),
    agent: Some("team/ops/night"),
    seconds: 3600,
  )
}

fn created(db: pog.Connection, person_id: String) -> Created {
  let assert Ok(created) = create(db, person_id, fresh("r-"), "Night")
  created
}

fn key(created: Created, person_id: String) -> Key {
  Key(
    id: created.id,
    person_id:,
    name: "Night",
    team: Some("ops"),
    agent: Some("team/ops/night"),
  )
}

fn age(db: pog.Connection, created: Created, seconds: Float) -> Nil {
  let assert Ok(returned) = sql.age_key(db, created.id, seconds)
  assert returned.count == 1
}

pub fn a_program_shows_the_secret_and_gets_its_key_test() -> Nil {
  use db <- with_db
  let person = fresh("p-")
  let created = created(db, person)
  assert api_keys.is_secret(created.secret)
  assert api_keys.admit(db, secret: created.secret) == Ok(key(created, person))
  assert api_keys.admit(db, secret: created.secret <> "x")
    == Error(api_keys.UnknownKey)
  // What the table and the list hold is no secret.
  let assert Ok(returned) = sql.read_row(db, created.id)
  let assert [row] = returned.rows
  assert !string.contains(row.content, created.secret)
  let assert Ok([listed]) = api_keys.of_person(db, person_id: person)
  assert listed.key == key(created, person)
  assert listed.expires_at == created.expires_at
  assert listed.expires_at - listed.created_at == 3600
  assert option.is_some(listed.used_at)
  assert listed.state == api_keys.Works
}

/// The first answer was lost, so nobody can have used its secret.
pub fn a_repeat_gives_the_same_key_a_new_secret_test() -> Nil {
  use db <- with_db
  let person = fresh("p-")
  let assert Ok(lost) = create(db, person, "r-1", "Night")
  let assert Ok(again) = create(db, person, "r-1", "Night")
  assert again.id == lost.id
  assert api_keys.admit(db, secret: lost.secret) == Error(api_keys.UnknownKey)
  assert create(db, person, "r-1", "Other") == Error(api_keys.RequestKeyReused)
  let assert Ok(_) = api_keys.admit(db, secret: again.secret)
  // A program has it now: a repeat must not take it away.
  assert create(db, person, "r-1", "Night") == Error(api_keys.RequestKeyReused)
  let assert Ok(_) = api_keys.admit(db, secret: again.secret)
  let assert Ok([_]) = api_keys.of_person(db, person_id: person)
  // The request keys of other people are their own.
  let assert Ok(_) = create(db, fresh("p-"), "r-1", "Other")
  Nil
}

pub fn a_key_ends_by_itself_test() -> Nil {
  use db <- with_db
  let person = fresh("p-")
  let created = created(db, person)
  let session = fresh("s-")
  assert api_keys.keep_session(db, session_id: session, key_id: created.id)
    == Ok(Nil)
  age(db, created, 3590.0)
  let assert Ok(_) = api_keys.admit(db, secret: created.secret)
  assert api_keys.payer(db, session_id: session)
    == Ok(Some(api_keys.Payer(created.id, api_keys.Works)))
  age(db, created, 11.0)
  assert api_keys.admit(db, secret: created.secret)
    == Error(api_keys.KeyExpired)
  assert api_keys.state(db, key_id: created.id) == Ok(Some(api_keys.Expired))
  assert api_keys.payer(db, session_id: session)
    == Ok(Some(api_keys.Payer(created.id, api_keys.Expired)))
  let assert Ok([listed]) = api_keys.of_person(db, person_id: person)
  assert listed.state == api_keys.Expired
}

pub fn only_its_owner_revokes_a_key_test() -> Nil {
  use db <- with_db
  let person = fresh("p-")
  let created = created(db, person)
  let revoke = fn(person_id) {
    api_keys.revoke(db, person_id:, key_id: created.id)
  }
  assert revoke(fresh("p-")) == Ok(None)
  let assert Ok(_) = api_keys.admit(db, secret: created.secret)
  assert revoke(person) == Ok(Some(api_keys.RevokedNow))
  assert revoke(person) == Ok(Some(api_keys.RevokedBefore))
  assert api_keys.admit(db, secret: created.secret)
    == Error(api_keys.KeyRevoked)
  assert api_keys.state(db, key_id: created.id) == Ok(Some(api_keys.Revoked))
  assert api_keys.of_person(db, person_id: person) == Ok([])
}

pub fn a_conversation_keeps_its_first_key_test() -> Nil {
  use db <- with_db
  let person = fresh("p-")
  let session = fresh("s-")
  assert api_keys.payer(db, session_id: session) == Ok(None)
  let first = created(db, person)
  let keep = fn(created: Created) {
    api_keys.keep_session(db, session_id: session, key_id: created.id)
  }
  assert keep(first) == Ok(Nil)
  assert keep(created(db, person)) == Ok(Nil)
  assert api_keys.payer(db, session_id: session)
    == Ok(Some(api_keys.Payer(first.id, api_keys.Works)))
}

/// How many of a few more requests than a minute allows get through, all at the
/// same time.
fn hurried(db: pog.Connection, created: Created) -> Int {
  let answers = process.new_subject()
  list.repeat(Nil, 4)
  |> list.each(fn(_) {
    process.spawn(fn() {
      list.repeat(Nil, api_keys.minute_limit / 4 + 5)
      |> list.each(fn(_) {
        process.send(answers, api_keys.admit(db, secret: created.secret))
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
  use db <- with_db
  let person = fresh("p-")
  let first = created(db, person)
  // A new minute can begin during the first try, but not during both.
  let #(used, passed) = case hurried(db, first) {
    passed if passed == api_keys.minute_limit -> #(first, passed)
    _ -> {
      let second = created(db, person)
      #(second, hurried(db, second))
    }
  }
  assert passed == api_keys.minute_limit
  age(db, used, 60.0)
  let assert Ok(_) = api_keys.admit(db, secret: used.secret)
  Nil
}

/// Without the lock of the person several of them would see the last place.
pub fn keys_made_at_the_same_time_keep_the_limit_test() -> Nil {
  use db <- with_db
  let person = fresh("p-")
  list.repeat(Nil, api_keys.person_limit - 1)
  |> list.each(fn(_) { created(db, person) })
  let answers = process.new_subject()
  list.repeat(Nil, 6)
  |> list.each(fn(_) {
    process.spawn(fn() {
      process.send(answers, create(db, person, fresh("r-"), "Night"))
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
  // One that is gone makes room, and other people have their own.
  let assert Ok([listed, ..]) = api_keys.of_person(db, person_id: person)
  let assert Ok(_) =
    api_keys.revoke(db, person_id: person, key_id: listed.key.id)
  let assert Ok(_) = create(db, person, fresh("r-"), "Night")
  let assert Ok(_) = create(db, fresh("p-"), fresh("r-"), "Night")
  Nil
}

/// In a transaction that is taken back, because it ends the keys of every test.
pub fn after_a_restore_no_key_works_test() -> Nil {
  use db <- with_db
  let created = created(db, fresh("p-"))
  let assert Error(pog.TransactionRolledBack(found)) =
    pog.transaction(db, fn(tx) {
      let assert Ok(ended) = api_keys.revoke_every(tx)
      assert ended >= 1
      Error(api_keys.state(tx, key_id: created.id))
    })
  assert found == Ok(Some(api_keys.Revoked))
  assert api_keys.state(db, key_id: created.id) == Ok(Some(api_keys.Works))
}

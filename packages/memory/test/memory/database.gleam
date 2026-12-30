//// Helpers of the postgres tests: a pool, people who signed in, teams and
//// records, all through public entries.

import audit
import envoy
import gleam/bit_array
import gleam/crypto
import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import memory
import people
import pog
import rights
import storage

/// Each test appoints its own administrator, so they must not run at once.
pub fn with_db(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) = storage.pool(process.new_name("test_pool"), url, 6)
  let assert Ok(started) = pog.start(config)
  run(started.data)
  process.send_exit(started.pid)
}

pub fn fresh(prefix: String) -> String {
  let random = crypto.strong_random_bytes(8) |> bit_array.base16_encode
  prefix <> "-" <> string.lowercase(random)
}

/// Somebody of a company who has just signed in.
pub fn someone(database: pog.Connection) -> String {
  let subject = fresh("subject")
  let word = people.Confirmed(subject:, name: "Somebody", refresh_token: None)
  let provider =
    people.custom_provider(
      issuer: "https://login.example",
      fresh_seconds: 300,
      grant_secret: "a secret for the grants of tests",
      sign_in_url: fn(_) { Ok("https://login.example") },
      grant_url: fn(_, _) { Ok("https://login.example") },
      exchange: fn(_, _) { Ok(word) },
      refresh: fn(_, _) { Ok(word) },
    )
  let attempt = people.new_attempt()
  let store = people.postgres(database)
  let assert Ok(people.SignedIn(person:, ..)) =
    people.sign_in_company(
      store,
      provider,
      door: people.Everybody(first_administrator: None),
      attempt:,
      state: people.attempt_state(attempt),
      code: "code",
      open: fn(_, start) { start(store, False) },
    )
  person.id
}

/// A new team, without `team/`, and its lead. The administrator who creates it
/// is gone again: there is one at a time.
pub fn team(database: pog.Connection) -> #(String, String) {
  let admin = administrator(database)
  let lead = someone(database)
  let name = fresh("t")
  let assert Ok(_) =
    rights.create_team(rights.postgres(database), team: name, person: admin)
  role(database, #(name, admin), lead, Some(rights.Lead), 0)
  dismiss(database, admin)
  #(name, lead)
}

pub fn administrator(database: pog.Connection) -> String {
  let admin = someone(database)
  let assert Ok(_) =
    rights.first_administrator(rights.postgres(database), person: admin)
  admin
}

pub fn dismiss(database: pog.Connection, admin: String) -> Nil {
  let assert Ok(Nil) =
    rights.remove_person(
      rights.postgres(database),
      member: admin,
      by: "installation",
    )
  Nil
}

/// `role` `None` takes the person out. `seen` is the number of earlier changes.
pub fn role(
  database: pog.Connection,
  team: #(String, String),
  member: String,
  role: option.Option(rights.Role),
  seen: Int,
) -> Nil {
  let assert Ok(_) =
    rights.change_role(
      rights.postgres(database),
      scope: "team/" <> team.0,
      member:,
      role:,
      seen:,
      person: team.1,
    )
  Nil
}

pub fn member(database: pog.Connection, team: #(String, String)) -> String {
  let person = someone(database)
  role(database, team, person, Some(rights.Member), 0)
  person
}

pub fn added(database: pog.Connection, person: String, text: String) -> String {
  let record_id = fresh("m")
  let assert Ok(memory.Applied) =
    memory.add(memory.postgres(database), person:, record_id:, text:)
  record_id
}

pub fn shared(
  database: pog.Connection,
  person: String,
  record_id: String,
  team: #(String, String),
) -> String {
  let assert Ok(memory.Copy(record_id:, ..)) =
    memory.share(
      memory.postgres(database),
      person:,
      record_id:,
      team: team.0,
      copy_id: fresh("m"),
    )
  record_id
}

pub fn texts(records: List(memory.Record)) -> List(String) {
  list.map(records, fn(record) { record.text })
}

/// Runs every job at the same time and collects the answers in the order of
/// the jobs.
pub fn at_once(jobs: List(fn() -> a)) -> List(a) {
  list.map(jobs, fn(job) {
    let inbox: Subject(a) = process.new_subject()
    process.spawn(fn() { process.send(inbox, job()) })
    inbox
  })
  |> list.map(fn(inbox) {
    let assert Ok(value) = process.receive(inbox, within: 20_000)
    value
  })
}

/// The person may not sign in any more and has no role.
pub fn shut_out(
  database: pog.Connection,
  person: String,
) -> Result(Nil, rights.Refusal) {
  let assert Ok(Nil) =
    people.disable(
      people.postgres(database),
      person_id: person,
      by: audit.Installation,
    )
  rights.remove_person(
    rights.postgres(database),
    member: person,
    by: "installation",
  )
}

/// A database that does not answer.
pub fn away(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(config) =
    storage.pool(
      process.new_name("closed_port"),
      "postgres://nobody@127.0.0.1:1/none",
      1,
    )
  let assert Ok(started) = pog.start(config)
  run(started.data)
  process.send_exit(started.pid)
}

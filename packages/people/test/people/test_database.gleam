//// Helpers of the postgres tests: one pool, a person of their own for each test
//// and a provider that says what the test wants.

import envoy
import gleam/bit_array
import gleam/crypto
import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/option.{None, Some}
import people
import people/attempt
import people/domain
import people/ports
import people/secret
import people/test_database/sql
import people/vault
import people_background as away
import pog
import storage

pub const issuer = "https://login.example"

pub const grant_secret = "the secret of the hub"

pub fn with_db(run: fn(pog.Connection) -> a) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) = storage.pool(process.new_name("test_pool"), url, 6)
  let assert Ok(started) = pog.start(config)
  let _ = run(started.data)
  // Otherwise the pools of all tests together take every connection. After a
  // failed test the link does the same.
  process.send_exit(started.pid)
}

/// A real pool with no database behind it. Use a short queue deadline and
/// leave the working PostgreSQL pools of other tests alone.
pub fn with_unavailable(run: fn(pog.Connection) -> a) -> Nil {
  let url = "postgres://nobody@127.0.0.1:1/none"
  let assert Ok(config) =
    storage.pool(process.new_name("unavailable_pool"), url, 1)
  let assert Ok(started) =
    config
    |> pog.queue_target(50)
    |> pog.queue_interval(50)
    |> pog.start
  let _ = run(started.data)
  process.send_exit(started.pid)
}

pub fn fresh() -> String {
  crypto.strong_random_bytes(8) |> bit_array.base16_encode
}

/// Every question to the provider is written down.
pub fn provider(
  asked: Subject(String),
  subject: String,
  refresh: fn() -> Result(ports.Confirmed, ports.ProviderError),
) -> people.Provider {
  ports.Provider(
    issuer:,
    fresh_seconds: domain.fresh_limit,
    vault: vault.vault(grant_secret),
    sign_in_url: fn(_) { Ok(issuer) },
    grant_url: fn(_, _) { Ok(issuer) },
    exchange: fn(_, _) { Ok(word(subject)) },
    refresh: fn(token, _) {
      process.send(asked, token)
      refresh()
    },
    elsewhere: fn(_) { Ok(None) },
  )
}

pub fn word(subject: String) -> ports.Confirmed {
  ports.Confirmed(
    subject:,
    name: "Ada",
    verified_email: None,
    refresh_token: Some("refresh-token"),
  )
}

pub fn sign_in(
  store: people.Store,
  provider: people.Provider,
) -> Result(people.SignedIn, people.Refusal) {
  sign_in_at(store, provider, people.Everybody(first_administrator: None))
}

pub fn sign_in_at(
  store: people.Store,
  provider: people.Provider,
  door: people.Door,
) -> Result(people.SignedIn, people.Refusal) {
  let attempt = people.new_attempt()
  let state = attempt.state(attempt)
  people.sign_in_company(
    store,
    provider,
    door:,
    attempt:,
    state:,
    code: "code",
    open: fn(named, start) { start(store, named != None) },
  )
}

/// The browser of a signed-in person comes back with a background grant.
pub fn give(
  store: people.Store,
  provider: people.Provider,
  person_id: String,
) -> Result(Nil, people.Refusal) {
  let attempt = people.new_attempt()
  let state = attempt.state(attempt)
  use keep <- away.keep_grant(
    store,
    Some(provider),
    person_id,
    attempt,
    state,
    "code",
  )
  keep(store)
}

/// As if the provider had vouched for the person so many seconds ago.
pub fn age_word(
  database: pog.Connection,
  person_id: String,
  seconds: Float,
) -> Nil {
  let assert Ok(returned) = sql.age_word(database, person_id, seconds)
  assert returned.count == 1
}

/// As if the last question about the person had begun and had been left without
/// an answer so many seconds ago.
pub fn age_question(
  database: pog.Connection,
  person_id: String,
  asked: Float,
  silent: Float,
) -> Nil {
  let assert Ok(returned) = sql.age_question(database, person_id, asked, silent)
  assert returned.count == 1
}

pub fn digest(cookie: String) -> String {
  let assert Ok(secret) = secret.from_text(cookie)
  secret.digest(secret)
}

pub fn age(
  database: pog.Connection,
  cookie: String,
  started: Float,
  seen: Float,
  confirmed: Float,
) -> Nil {
  let assert Ok(returned) =
    sql.age_session(database, digest(cookie), started, seen, confirmed)
  assert returned.count == 1
}

/// Runs every job at the same time and collects the answers in the order of
/// the jobs.
pub fn at_once(jobs: List(fn() -> a)) -> List(a) {
  let inboxes =
    list.map(jobs, fn(job) {
      let inbox: Subject(a) = process.new_subject()
      process.spawn(fn() { process.send(inbox, job()) })
      inbox
    })
  list.map(inboxes, fn(inbox) {
    let assert Ok(value) = process.receive(inbox, within: 20_000)
    value
  })
}

//// The module through its public file on a real PostgreSQL with every
//// migration applied.

import egress
import envoy
import gleam/erlang/process
import gleam/int
import gleam/option.{None, Some}
import pog
import storage

fn with_db(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) = storage.pool(process.new_name("test_pool"), url, 2)
  let assert Ok(started) = pog.start(config)
  run(started.data)
  process.send_exit(started.pid)
}

fn fresh_team() -> String {
  "team/t" <> int.to_string(int.random(1_000_000_000))
}

pub fn a_team_list_counts_for_its_team_only_test() -> Nil {
  use db <- with_db
  let team = fresh_team()
  let other = fresh_team()
  let mirror = Some(["mirror.example.com"])
  let assert Ok(Nil) = egress.set(db, team, mirror)
  let assert Ok(Nil) = egress.set(db, other, Some([]))
  assert egress.allowed(db, team: Some(team), agent: None) == Ok(mirror)
  assert egress.allowed(db, team: Some(other), agent: None) == Ok(Some([]))
  assert egress.allowed(db, team: Some(team), agent: Some(["pypi.org"]))
    == Ok(Some([]))
  let assert Ok(Nil) = egress.set(db, team, None)
  assert egress.find(db, team) == Ok(None)
}

pub fn without_its_own_list_a_team_has_the_one_of_the_company_test() -> Nil {
  use db <- with_db
  let before = egress.find(db, egress.company)
  let team = fresh_team()
  let assert Ok(Nil) = egress.set(db, egress.company, Some(["pypi.org"]))
  assert egress.allowed(db, team: Some(team), agent: None)
    == Ok(Some(["pypi.org"]))
  assert egress.allowed(db, team: None, agent: None) == Ok(Some(["pypi.org"]))
  let assert Ok(before) = before
  assert egress.set(db, egress.company, before) == Ok(Nil)
}

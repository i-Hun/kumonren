//// What can be made into a key, without a database.

import api_keys/domain.{type Key, type NewKey, Key, Person, Team}
import api_keys/store
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import pog

fn named(name: String) -> Key {
  Key(id: "a", owner: Person("p"), name:, team: None, agent: None)
}

fn create(name: String, seconds: Int) -> Result(NewKey, domain.Invalid) {
  domain.new_key(named(name), digest: "d", request_key: "r", seconds:)
}

pub fn a_name_is_one_line_that_says_something_test() -> Nil {
  let kept = fn(name) {
    create(name, 60) |> result.map(fn(new) { new.key.name })
  }
  assert kept(" Ночной отчёт ") == Ok("Ночной отчёт")
  let longest = string.repeat("я", 100)
  assert kept(longest) == Ok(longest)
  use name <- list.each(["", "  ", longest <> "я", "a\nb", "a\u{0000}"])
  assert create(name, 60) == Error(domain.InvalidName)
}

pub fn a_key_has_an_end_within_a_year_test() -> Nil {
  let assert Ok(_) = create("n", 1)
  let assert Ok(_) = create("n", domain.longest_seconds)
  use seconds <- list.each([0, -1, domain.longest_seconds + 1])
  assert create("n", seconds) == Error(domain.InvalidPeriod)
}

pub fn an_owner_has_a_limited_number_of_other_keys_test() -> Nil {
  assert domain.has_room(domain.owner_limit - 1)
  assert !domain.has_room(domain.owner_limit)
  assert !domain.has_room(domain.owner_limit + 1)
}

/// Whatever the request says: the key opens nothing outside of its team.
pub fn a_key_of_a_team_asks_the_agent_of_this_team_test() -> Nil {
  let asked = fn(owner, team) {
    let key = Key(id: "a", owner:, name: "n", team:, agent: None)
    let assert Ok(new) =
      domain.new_key(key, digest: "d", request_key: "r", seconds: 60)
    new.key.team
  }
  assert asked(Team("ops"), None) == Some("ops")
  assert asked(Team("ops"), Some("sales")) == Some("ops")
  assert asked(Person("p"), Some("sales")) == Some("sales")
  assert asked(Person("p"), None) == None
}

pub fn a_failed_query_says_whether_to_retry_test() -> Nil {
  let unavailable: Result(Nil, pog.QueryError) =
    Error(pog.ConnectionUnavailable)
  let defect: Result(Nil, pog.QueryError) =
    Error(pog.PostgresqlError("42P01", "undefined_table", "no table"))
  assert store.query(unavailable) == Error(store.StoreUnavailable)
  assert store.query(defect)
    == Error(store.StoreDefect("42P01 undefined_table"))
}

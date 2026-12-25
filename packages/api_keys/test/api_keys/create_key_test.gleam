//// Which keys are made and under what name, with a fake store.

import api_keys/create_key/handler
import api_keys/domain.{type Key, type NewKey, Key, Person, Team}
import api_keys/ports.{type Store, type Stored, Store, Stored}
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string

fn named(name: String) -> Key {
  Key(id: "a", owner: Person("p"), name:, team: None, agent: None)
}

/// An owner with so many other keys. The key comes back under its own name.
fn having(others: Int) -> Store {
  let add = fn(new: NewKey) {
    Ok(Some(Stored(id: new.key.name, expires_at: new.seconds)))
  }
  Store(others: fn(_) { Ok(others) }, add:)
}

/// The test fails when the handler asks for anything.
fn untouched() -> Store {
  let others = fn(_) { panic as "others" }
  let add = fn(_) { panic as "add" }
  Store(others:, add:)
}

fn create(
  store: Store,
  name: String,
  seconds: Int,
) -> Result(Stored, handler.Refusal) {
  handler.handle(store, named(name), digest: "d", request_key: "r", seconds:)
}

pub fn a_name_is_one_line_that_says_something_test() -> Nil {
  let kept = fn(name) {
    create(having(0), name, 60) |> result.map(fn(stored) { stored.id })
  }
  assert kept(" Ночной отчёт ") == Ok("Ночной отчёт")
  let longest = string.repeat("я", 100)
  assert kept(longest) == Ok(longest)
  use name <- list.each(["", "  ", longest <> "я", "a\nb", "a\u{0000}"])
  assert create(untouched(), name, 60)
    == Error(handler.Rejected(domain.InvalidName))
}

pub fn a_key_has_an_end_within_a_year_test() -> Nil {
  let assert Ok(_) = create(having(0), "n", 1)
  let assert Ok(_) = create(having(0), "n", domain.longest_seconds)
  use seconds <- list.each([0, -1, domain.longest_seconds + 1])
  assert create(untouched(), "n", seconds)
    == Error(handler.Rejected(domain.InvalidPeriod))
}

pub fn an_owner_has_a_limited_number_of_keys_test() -> Nil {
  let assert Ok(_) = create(having(domain.owner_limit - 1), "n", 60)
  assert create(having(domain.owner_limit), "n", 60) == Error(handler.TooMany)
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

pub fn a_request_key_of_another_key_is_refused_test() -> Nil {
  let store = Store(..having(0), add: fn(_) { Ok(None) })
  assert create(store, "n", 60) == Error(handler.RequestKeyReused)
}

pub fn a_failure_of_the_store_is_named_test() -> Nil {
  use error <- list.each([
    ports.StoreUnavailable,
    ports.StoreDefect("no table"),
  ])
  use store <- list.each([
    Store(..having(0), others: fn(_) { Error(error) }),
    Store(..having(0), add: fn(_) { Error(error) }),
  ])
  assert create(store, "n", 60) == Error(handler.NotStored(error))
}

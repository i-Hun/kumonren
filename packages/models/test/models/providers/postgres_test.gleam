//// `DATABASE_URL` must point at a disposable database with every migration
//// applied.

import envoy
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import model_providers
import models/providers/domain.{Anthropic, Bedrock, CloudRole, Key, Settings}
import models/providers/postgres.{Stored}
import pog
import storage

fn with_db(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) =
    storage.pool(process.new_name("model_providers_test_pool"), url, 1)
  let assert Ok(started) = pog.start(config)
  run(started.data)
}

pub fn a_provider_is_added_changed_and_removed_test() -> Nil {
  use database <- with_db
  let name = "p" <> int.to_string(int.random(1_000_000_000))
  let models = [domain.Model("claude-x", [#("input_price", "5")])]
  let read = fn() {
    let assert Ok(all) = model_providers.all(database)
    list.find(all, fn(one) { one.name == name })
  }
  let first =
    Stored(name, Settings(Anthropic, "", "", "", Key), <<1, 2>>, models, 1)
  let assert Ok(Some(one)) =
    model_providers.save(database, first, revision: None)
  assert read() == Ok(Stored(..first, revision: one))
  // A second person with the same name does not take it over.
  let assert Ok(None) = model_providers.save(database, first, revision: None)

  let signed_in = Settings(Bedrock, "", "eu-west-1", "", CloudRole("arn"))
  let second = Stored(name, signed_in, <<>>, [], 2)
  let assert Ok(Some(two)) =
    model_providers.save(database, second, revision: Some(one))
  assert two > one
  assert read() == Ok(Stored(..second, revision: two))
  // Nor does one who read the provider before that change.
  let assert Ok(None) =
    model_providers.save(database, first, revision: Some(one))
  assert read() == Ok(Stored(..second, revision: two))

  let assert Ok(True) = model_providers.remove(database, name)
  let assert Ok(False) = model_providers.remove(database, name)
  let assert Ok(None) =
    model_providers.save(database, second, revision: Some(two))
  assert read() == Error(Nil)
}

/// A form that was read before a removal holds a number that must not come back.
pub fn a_revision_is_never_given_twice_test() -> Nil {
  use database <- with_db
  let name = "r" <> int.to_string(int.random(1_000_000_000))
  let stored = Stored(name, Settings(Anthropic, "", "", "", Key), <<1>>, [], 1)
  let save = fn(revision) { model_providers.save(database, stored, revision:) }
  let assert Ok(Some(added)) = save(None)
  let assert Ok(Some(once)) = save(Some(added))
  let assert Ok(Some(twice)) = save(Some(once))
  let assert Ok(True) = model_providers.remove(database, name)
  let assert Ok(Some(again)) = save(None)
  assert again > twice
  assert save(Some(once)) == Ok(None)
  let assert Ok(True) = model_providers.remove(database, name)
  Nil
}

pub fn a_key_is_replaced_only_while_it_is_the_same_test() -> Nil {
  use database <- with_db
  let name = "k" <> int.to_string(int.random(1_000_000_000))
  let stored = Stored(name, Settings(Anthropic, "", "", "", Key), <<1>>, [], 1)
  let assert Ok(Some(one)) =
    model_providers.save(database, stored, revision: None)
  let replace = model_providers.replace_key(
    database,
    before: Stored(..stored, revision: one),
    sealed_key: _,
  )
  assert replace(<<2>>) == Ok(True)
  assert replace(<<3>>) == Ok(False)
  let assert Ok(True) = model_providers.remove(database, name)
  Nil
}

/// The table refuses a key without a value and a role with one.
pub fn a_key_and_a_role_exclude_each_other_test() -> Nil {
  use database <- with_db
  let save = fn(sign_in, key) {
    let settings = Settings(Bedrock, "", "eu", "", sign_in)
    Stored("never", settings, key, [], 1)
    |> model_providers.save(database, _, revision: None)
  }
  let assert Error(storage.Constraint(_)) = save(Key, <<>>)
  let assert Error(storage.Constraint(_)) = save(CloudRole(""), <<1>>)
  Nil
}

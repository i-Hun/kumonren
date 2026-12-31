//// What an administrator sets about the directory, on a real PostgreSQL.

import directory_settings
import envoy
import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import pog
import storage

fn with_database(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(address) = envoy.get("DATABASE_URL")
  let assert Ok(config) =
    storage.pool(process.new_name("test_pool"), address, 2)
  let assert Ok(started) = pog.start(config)
  let assert Error(pog.TransactionRolledBack(Nil)) =
    pog.transaction(started.data, fn(transaction) {
      run(transaction)
      Error(Nil)
    })
  process.send_exit(started.pid)
}

pub fn two_people_do_not_overwrite_the_settings_test() -> Nil {
  use database <- with_database
  assert directory_settings.read(database) == Ok(None)
  let to = fn(claim, revision) {
    directory_settings.settings(claim, ["a=team/a:lead"], ["x", "y"], revision)
  }
  assert directory_settings.save(database, to("oid", 7)) == Ok(None)
  let assert Ok(Some(first)) = directory_settings.save(database, to("oid", 0))
  assert directory_settings.read(database) == Ok(Some(to("oid", first)))
  assert directory_settings.save(database, to("sub", 0)) == Ok(None)
  let assert Ok(Some(second)) =
    directory_settings.save(database, to("sub", first))
  assert directory_settings.save(database, to("oid", first)) == Ok(None)
  assert directory_settings.read(database) == Ok(Some(to("sub", second)))
  assert directory_settings.drop(database, first) == Ok(False)
  assert directory_settings.drop(database, second) == Ok(True)
  assert directory_settings.read(database) == Ok(None)
}

pub fn a_key_is_kept_as_a_digest_test() -> Nil {
  use database <- with_database
  let assert Ok(before) = directory_settings.keys(database)
  let assert Ok(#(id, key)) = directory_settings.new_key(database)
  let assert Ok(#(other, second)) = directory_settings.new_key(database)
  assert key != second && string.length(key) > 40
  let assert Ok(keys) = directory_settings.keys(database)
  assert list.length(keys) == list.length(before) + 2
  let assert Ok(kept) = list.find(keys, fn(one) { one.id == id })
  assert kept.digest == directory_settings.digest(key)
  assert !string.contains(string.inspect(keys), key)
  assert directory_settings.remove_key(database, id) == Ok(True)
  assert directory_settings.remove_key(database, id) == Ok(False)
  let assert Ok(keys) = directory_settings.keys(database)
  assert list.any(keys, fn(one) { one.id == other })
}

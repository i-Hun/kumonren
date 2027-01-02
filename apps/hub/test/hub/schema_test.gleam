//// A hub works only on a schema that has its migrations and still serves it.

import gleam/erlang/process
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/schema
import hub/support
import pog
import simplifile
import storage

pub fn the_hub_knows_the_last_migration_test() -> Nil {
  let assert Ok(files) = simplifile.read_directory("../../migrations")
  let last =
    list.filter(files, string.ends_with(_, ".sql"))
    |> list.sort(string.compare)
    |> list.last
  assert last == Ok(schema.newest)
}

/// Nothing that `change` does to the schema stays.
fn after(change: String, run: fn(pog.Connection) -> Nil) -> Nil {
  use database <- support.with_database
  let assert Error(pog.TransactionRolledBack(Nil)) = {
    use transaction <- pog.transaction(database)
    let assert Ok(_) = pog.query(change) |> pog.execute(transaction)
    run(transaction)
    Error(Nil)
  }
  Nil
}

/// Migrations run before the hubs of their release replace the older ones.
pub fn an_older_hub_serves_on_a_newer_schema_test() -> Nil {
  use database <- after(
    "insert into public.schema_migration (name, sha256)"
    <> " values ('0999_tasks__later.sql', '')",
  )
  assert schema.check(database) == Ok(Nil)
}

pub fn the_hub_needs_legacy_turn_classification_before_serving_test() -> Nil {
  let previous = "0219_approvals__card_scope.sql"
  use database <- after(
    "delete from public.schema_migration where name > '" <> previous <> "'",
  )
  assert schema.check_for(database, previous) == Ok(Nil)
  assert schema.check(database) == Error(schema.Behind)
  let assert #(False, Some(_)) = ends(database)
  Nil
}

pub fn a_hub_without_its_migration_stops_test() -> Nil {
  use database <- after(
    "delete from public.schema_migration where name = '" <> schema.newest <> "'",
  )
  assert schema.check(database) == Error(schema.Behind)
  assert ends(database)
    == #(
      False,
      Some(
        "the database lacks migration "
        <> schema.newest
        <> " of this release. Run its migrations first.",
      ),
    )
}

pub fn a_schema_can_end_the_hubs_before_a_migration_test() -> Nil {
  use database <- after("update installation.state set oldest_hub = 216")
  assert schema.check(database) == Ok(Nil)
  let assert Ok(_) =
    pog.query("update installation.state set oldest_hub = 9000")
    |> pog.execute(database)
  assert schema.check(database) == Error(schema.TooOld(9000))
  let assert #(False, Some(why)) = ends(database)
  assert string.starts_with(
    why,
    "the database needs a hub that knows migration 9000, and this one ends at ",
  )
}

pub fn a_missing_schema_floor_prevents_startup_and_readiness_test() -> Nil {
  use database <- after("delete from installation.state")
  let assert Error(schema.Unread(storage.Defect(_))) = schema.check(database)
  assert ends(database) == #(False, None)
}

pub fn a_hub_that_cannot_ask_goes_on_unready_test() -> Nil {
  use nowhere <- support.nowhere
  assert schema.check(nowhere) == Error(schema.Unread(storage.Unavailable))
  assert ends(nowhere) == #(False, None)
}

/// Whether the hub is ready, and why it ends.
fn ends(database: pog.Connection) -> #(Bool, Option(String)) {
  let inbox = process.new_subject()
  let ready = schema.ready(database, ended: process.send(inbox, _))
  #(ready, process.receive(inbox, 0) |> option.from_result)
}

//// First publication must see committed catalog writers and disabled servers.

import gleam/erlang/process
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import mcp_hub
import mcp_hub/catalog_store/sql as catalog_sql
import mcp_hub/catalog_support
import mcp_hub/support
import pog
import storage

const person = "ada"

fn publish_if_empty(
  database: pog.Connection,
  scope: String,
  name: String,
) -> Result(Option(mcp_hub.Published), mcp_hub.CatalogRefusal) {
  mcp_hub.publish_server_if_empty(
    mcp_hub.catalog(database),
    scope:,
    name:,
    body: catalog_support.crm,
    person:,
  )
}

fn names_in(database: pog.Connection, scope: String) -> List(String) {
  let keys =
    mcp_hub.keys(database, catalog_support.vault(), mcp_hub.ask_provider)
  let assert Ok(servers) =
    mcp_hub.servers_of(mcp_hub.catalog(database), keys, scopes: [scope])
  list.map(servers, fn(server) { server.name })
}

pub fn an_empty_scope_publishes_its_first_server_test() -> Nil {
  use database <- support.with_database
  let scope = "team/" <> support.fresh_name()
  let name = support.fresh_name()
  assert publish_if_empty(database, scope, name)
    == Ok(Some(mcp_hub.Published(1)))
  assert names_in(database, scope) == [name]
}

pub fn a_disabled_server_still_occupies_its_scope_test() -> Nil {
  use database <- support.with_database
  let catalog = mcp_hub.catalog(database)
  let scope = "team/" <> support.fresh_name()
  let name = support.fresh_name()
  let assert Ok(mcp_hub.Published(1)) =
    mcp_hub.publish_server(catalog, scope, name, catalog_support.crm, person)
  let assert Ok(Nil) =
    mcp_hub.switch_server(catalog, scope, name, mcp_hub.off, person)
  assert publish_if_empty(database, scope, support.fresh_name()) == Ok(None)
  assert names_in(database, scope) == [name]
}

pub fn first_publication_rechecks_the_scope_after_a_writer_commits_test() -> Nil {
  use database <- support.with_database
  use seed_database <- support.with_pool(1)
  let waiter = support.backend_pid(seed_database)
  let scope = "team/" <> support.fresh_name()
  let name = support.fresh_name()
  let seed = support.fresh_name()
  let done = process.new_subject()
  let assert Ok(early) = {
    use tx <- storage.transaction(database, on_failure: fn(_) {
      mcp_hub.CatalogUnavailable
    })
    use _ <- result.try(mcp_hub.publish_server(
      mcp_hub.catalog(tx),
      scope,
      name,
      catalog_support.crm,
      person,
    ))
    // The ordinary publication is not yet visible to a separate connection.
    // The two names differ, so a per-name lock cannot serialize them.
    process.spawn(fn() {
      process.send(done, publish_if_empty(seed_database, scope, seed))
    })
    Ok(support.await_lock(tx, support.backend_pid(tx), waiter, done, 100))
  }
  let assert None = early
  assert process.receive(done, within: 1000) == Ok(Ok(None))
  assert names_in(database, scope) == [name]
}

pub fn a_name_taken_in_another_scope_does_not_wait_on_its_row_test() -> Nil {
  use database <- support.with_database
  use seed_database <- support.with_pool(1)
  let waiter = support.backend_pid(seed_database)
  let owner = "team/" <> support.fresh_name()
  let scope = "team/" <> support.fresh_name()
  let name = support.fresh_name()
  let assert Ok(mcp_hub.Published(1)) =
    mcp_hub.publish_server(
      mcp_hub.catalog(database),
      owner,
      name,
      catalog_support.crm,
      person,
    )
  let done = process.new_subject()
  let assert Ok(early) = {
    use tx <- storage.transaction(database, on_failure: fn(failure) { failure })
    // Reviewed activation takes this row lock before requesting a write lock.
    let assert Ok(pog.Returned(rows: [_], ..)) =
      catalog_sql.lock_server(tx, name)
    process.spawn(fn() {
      process.send(done, publish_if_empty(seed_database, scope, name))
    })
    Ok(support.await_lock(tx, support.backend_pid(tx), waiter, done, 100))
  }
  assert early == Some(Error(mcp_hub.ServerNameTaken))
  assert names_in(database, scope) == []
}

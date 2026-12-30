//// Key saves and endpoint changes must not use two different catalog states.

import gleam/erlang/process
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import mcp_hub
import mcp_hub/catalog_support
import mcp_hub/distribution
import mcp_hub/ports
import mcp_hub/sql
import mcp_hub/support
import mcp_hub/vault
import pog
import registry
import storage

const person = "key-fence-owner"

const scope = "personal/key-fence-owner"

const old_endpoint = "https://crm.example/mcp"

const new_endpoint = "https://different.example/mcp"

fn keys(database: pog.Connection) -> mcp_hub.Keys {
  mcp_hub.keys(database, catalog_support.vault(), fn(_, _) {
    Error(ports.ProviderSilent)
  })
}

fn save(
  catalog: mcp_hub.Catalog,
  keys: mcp_hub.Keys,
  scope: String,
  name: String,
  header: String,
) -> Result(String, mcp_hub.CatalogRefusal) {
  mcp_hub.keep_server_key(
    catalog,
    keys,
    scope:,
    server: name,
    header:,
    value: "synthetic-fixture",
    person:,
  )
}

fn has_key(keys: mcp_hub.Keys, name: String) -> Result(Bool, ports.StoreError) {
  keys.find(name, vault.Everybody) |> result.map(option.is_some)
}

fn stage(
  database: pog.Connection,
  name: String,
  url: String,
  previous: Option(String),
) -> Result(String, mcp_hub.DistributionRefusal) {
  mcp_hub.distribution.stage(database, person, definition(name, url), previous)
}

fn definition(name: String, url: String) -> mcp_hub.DistributionServer {
  mcp_hub.distribution.server(name, "CRM", url, [#("find", "Find")])
}

fn enable(database: pog.Connection, name: String, url: String) -> Nil {
  let sha256 = mcp_hub.distribution.definition_digest(definition(name, url))
  let assert Ok(Nil) =
    mcp_hub.distribution.enable(database, scope, name, person, sha256)
  Nil
}

fn active_server(database: pog.Connection) -> #(String, String) {
  let name = "verify59-" <> support.fresh_name()
  let assert Ok(stamp) = stage(database, name, old_endpoint, None)
  enable(database, name, old_endpoint)
  #(name, stamp)
}

/// Commit the change after the credential request reads the old definition,
/// but before it can persist a credential selected from that definition.
fn changing_after_read(
  database: pog.Connection,
  change: fn() -> Nil,
) -> mcp_hub.Catalog {
  let catalog = mcp_hub.catalog(database)
  ports.Catalog(..catalog, body: fn(entry) {
    let body = catalog.body(entry)
    change()
    body
  })
}

pub fn a_changed_endpoint_refuses_a_key_save_that_read_the_old_endpoint_test() -> Nil {
  use _, database <- support.with_store
  let #(name, stamp) = active_server(database)
  let keys = keys(database)
  let stale =
    changing_after_read(database, fn() {
      let assert Ok(_) = stage(database, name, new_endpoint, Some(stamp))
      enable(database, name, new_endpoint)
    })
  assert save(stale, keys, scope, name, "x-key") == Error(mcp_hub.NoSuchServer)
  assert has_key(keys, name) == Ok(False)
  assert save(mcp_hub.catalog(database), keys, scope, name, "x-key")
    == Ok(new_endpoint)
}

pub fn a_staged_but_inactive_server_refuses_an_in_flight_key_save_test() -> Nil {
  use _, database <- support.with_store
  let #(name, stamp) = active_server(database)
  let keys = keys(database)
  let stale =
    changing_after_read(database, fn() {
      let assert Ok(_) = stage(database, name, old_endpoint, Some(stamp))
      Nil
    })
  assert save(stale, keys, scope, name, "x-key") == Error(mcp_hub.NoSuchServer)
  assert has_key(keys, name) == Ok(False)
}

pub fn changing_credential_mode_refuses_a_stale_key_even_at_the_same_url_test() -> Nil {
  use _, database <- support.with_store
  let #(name, _) = active_server(database)
  let keys = keys(database)
  let catalog = mcp_hub.catalog(database)
  let stale =
    changing_after_read(database, fn() {
      let personal =
        catalog_support.personal(catalog_support.crm)
        |> string.replace("https://login.example/token", old_endpoint)
      let assert Ok(_) =
        mcp_hub.publish_server(catalog, scope, name, personal, person)
      Nil
    })
  assert save(stale, keys, scope, name, vault.client_secret_header)
    == Error(mcp_hub.NoSuchServer)
  assert has_key(keys, name) == Ok(False)
  assert save(catalog, keys, scope, name, vault.client_secret_header)
    == Ok(old_endpoint)
}

pub fn reusing_a_name_in_a_different_scope_refuses_the_original_key_save_test() -> Nil {
  use _, database <- support.with_store
  let owner = support.fresh_name()
  let private = "personal/" <> owner
  let name = support.fresh_name()
  let keys = keys(database)
  let catalog = mcp_hub.catalog(database)
  let assert Ok(_) =
    mcp_hub.publish_server(catalog, private, name, catalog_support.crm, owner)
  let stale =
    changing_after_read(database, fn() {
      let assert Ok(Nil) = {
        use tx <- storage.transaction(database, on_failure: fn(error) { error })
        use _ <- result.try(mcp_hub.distribution.erase_person(tx, owner))
        registry.erase_scope(tx, private) |> result.replace(Nil)
      }
      let assert Ok(_) =
        mcp_hub.publish_server(
          catalog,
          "company",
          name,
          catalog_support.crm,
          owner,
        )
      Nil
    })
  assert save(stale, keys, private, name, "x-key")
    == Error(mcp_hub.NoSuchServer)
  assert has_key(keys, name) == Ok(False)
  assert save(catalog, keys, "company", name, "x-key") == Ok(old_endpoint)
}

fn pid(tx: pog.Connection) -> Int {
  let assert Ok(pog.Returned(rows: [row], ..)) = sql.current_backend(tx)
  row.pid
}

fn await_lock(
  tx: pog.Connection,
  blocker: Int,
  waiter: Int,
  completion: process.Subject(value),
  attempts: Int,
) -> Option(value) {
  let assert True = attempts > 0
  let assert Ok(pog.Returned(rows: [row], ..)) =
    sql.blocked_by(tx, blocker, waiter)
  case row.blocked {
    True -> None
    False ->
      case process.receive(completion, within: 10) {
        Ok(reply) -> Some(reply)
        Error(Nil) -> await_lock(tx, blocker, waiter, completion, attempts - 1)
      }
  }
}

pub fn a_key_save_already_writing_prevents_staging_a_new_endpoint_test() -> Nil {
  use _, database <- support.with_store
  let #(name, stamp) = active_server(database)
  let save_pid = process.new_subject()
  let saved = process.new_subject()
  let stage_pid = process.new_subject()
  let staged = process.new_subject()
  let assert Ok(early_stage) = {
    use tx <- storage.transaction(database, on_failure: fn(error) { error })
    // Hold the write just before it reaches the key table. Staging can still
    // read that table, but it must wait for the catalog decision of the save.
    let assert Ok(_) = sql.hold_key_writes(tx)
    process.spawn(fn() {
      let result = {
        use key_tx <- storage.transaction(database, on_failure: fn(_) {
          mcp_hub.CatalogUnavailable
        })
        process.send(save_pid, pid(key_tx))
        save(mcp_hub.catalog(key_tx), keys(key_tx), scope, name, "x-key")
      }
      process.send(saved, result)
    })
    let assert Ok(saving) = process.receive(save_pid, within: 1000)
    let assert None = await_lock(tx, pid(tx), saving, saved, 100)
    process.spawn(fn() {
      let result = {
        use stage_tx <- storage.transaction(database, on_failure: fn(_) {
          distribution.Unavailable
        })
        process.send(stage_pid, pid(stage_tx))
        stage(stage_tx, name, new_endpoint, Some(stamp))
      }
      process.send(staged, result)
    })
    let assert Ok(staging) = process.receive(stage_pid, within: 1000)
    Ok(await_lock(tx, saving, staging, staged, 100))
  }
  assert process.receive(saved, within: 1000) == Ok(Ok(old_endpoint))
  let stage_result = case early_stage {
    Some(result) -> result
    None -> {
      let assert Ok(result) = process.receive(staged, within: 1000)
      result
    }
  }
  assert stage_result == Error(distribution.EndpointHasKeys)
  assert has_key(keys(database), name) == Ok(True)
}

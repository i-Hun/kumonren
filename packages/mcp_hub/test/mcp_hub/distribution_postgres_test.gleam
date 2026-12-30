import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import mcp_hub
import mcp_hub/support
import pog
import registry
import storage

const person = "distribution-owner"

const scope = "personal/distribution-owner"

const endpoint = "https://example.com/mcp"

fn stage(
  database: pog.Connection,
  name: String,
  url: String,
  tool: String,
  previous: Option(String),
) -> Result(String, mcp_hub.DistributionRefusal) {
  mcp_hub.distribution.stage(
    database,
    person,
    server(name, url, tool),
    previous,
  )
}

fn server(
  name: String,
  url: String,
  tool: String,
) -> mcp_hub.DistributionServer {
  mcp_hub.distribution.server(name, "A server", url, [#(tool, "A tool")])
}

fn source(url: String, tool: String) -> String {
  "{\"url\":\""
  <> url
  <> "\",\"protocol\":\"2026-07-28\",\"key\":\"shared\",\"description\":\"A server\",\"tools\":[{\"name\":\""
  <> tool
  <> "\",\"description\":\"A tool\",\"input_schema\":{},\"output_schema\":{\"type\":\"string\"},\"mode\":\"ask\"}]}"
}

pub fn every_staged_version_needs_explicit_activation_test() -> Nil {
  use _, database <- support.with_store
  let catalog = mcp_hub.catalog(database)
  let name = support.fresh_name()
  let describe = fn(tool) {
    mcp_hub.describe_tool(catalog, [scope], name <> "/" <> tool)
  }
  let turn_on = fn() {
    mcp_hub.switch_server(catalog, scope, name, mcp_hub.on, person)
  }
  let assert Ok(first) = stage(database, name, endpoint, "first", None)
  assert describe("first") == Error(mcp_hub.NoSuchTool)
  assert turn_on() == Ok(Nil)
  let assert Ok(tool) = describe("first")
  assert tool.mode == mcp_hub.ask
  assert tool.input_schema
    == "{\"additionalProperties\":false,\"type\":\"object\"}"

  let assert Ok(second) = stage(database, name, endpoint, "second", Some(first))
  assert first != second
  assert describe("first") == Error(mcp_hub.NoSuchTool)
  assert describe("second") == Error(mcp_hub.NoSuchTool)
  assert turn_on() == Ok(Nil)
  let assert Ok(_) = describe("second")
  assert describe("first") == Error(mcp_hub.NoSuchTool)
}

pub fn preview_can_run_in_a_read_only_snapshot_test() -> Nil {
  use _, database <- support.with_store
  let name = support.fresh_name()
  let catalog = mcp_hub.catalog(database)
  let wanted = server(name, endpoint, "first")
  assert storage.snapshot(database, fn(read) {
      mcp_hub.distribution.check(read, person, wanted, None)
    })
    == Ok(Ok(Nil))
  // The name has not been reserved by the preview.
  assert mcp_hub.publish_server(
      catalog,
      "company",
      name,
      source(endpoint, "different"),
      "operator",
    )
    == Ok(mcp_hub.Published(1))
  let assert Ok(Error(_)) =
    storage.snapshot(database, fn(read) {
      mcp_hub.distribution.check(read, person, wanted, None)
    })
  Nil
}

pub fn staging_is_rolled_back_with_the_other_distribution_changes_test() -> Nil {
  use _, database <- support.with_store
  let catalog = mcp_hub.catalog(database)
  let name = support.fresh_name()
  let assert Ok(first) = stage(database, name, endpoint, "first", None)
  assert mcp_hub.switch_server(catalog, scope, name, mcp_hub.on, person)
    == Ok(Nil)
  let result =
    storage.transaction(
      database,
      on_failure: fn(_) { "unavailable" },
      run: fn(tx) {
        let assert Ok(_) = stage(tx, name, endpoint, "second", Some(first))
        Error("later change refused")
      },
    )
  assert result == Error("later change refused")
  let assert Ok(_) = mcp_hub.describe_tool(catalog, [scope], name <> "/first")
  let assert Ok(_) = stage(database, name, endpoint, "second", Some(first))
  assert mcp_hub.describe_tool(catalog, [scope], name <> "/second")
    == Error(mcp_hub.NoSuchTool)
}

pub fn another_owner_cannot_claim_the_name_test() -> Nil {
  use _, database <- support.with_store
  let name = support.fresh_name()
  let assert Ok(_) = stage(database, name, endpoint, "first", None)
  assert result.is_error(mcp_hub.distribution.stage(
    database,
    "another-owner",
    server(name, endpoint, "second"),
    None,
  ))
  assert result.is_error(stage(database, name, endpoint, "second", None))
}

pub fn a_distribution_cannot_reserve_a_builtin_name_test() -> Nil {
  use _, database <- support.with_store
  assert result.is_error(stage(
    database,
    "kumonren-" <> support.fresh_name(),
    endpoint,
    "first",
    None,
  ))
}

pub fn an_endpoint_must_be_plain_https_test() -> Nil {
  use _, database <- support.with_store
  list.each(
    [
      "http://example.com/mcp",
      "https://user:password@example.com/mcp",
      "https://example.com/mcp?token=private",
      "https://example.com/mcp#private",
      "https://example.com:/mcp",
      "https://example.com/other/../mcp",
      "https://example.com/%2e/mcp",
      "https://127.0.0.1/mcp",
      "https://0x7f000001/mcp",
      "https://127.0.0.0x01/mcp",
    ],
    fn(url) {
      assert result.is_error(stage(
        database,
        support.fresh_name(),
        url,
        "first",
        None,
      ))
    },
  )
}

pub fn a_saved_key_prevents_staging_a_different_endpoint_test() -> Nil {
  use _, database <- support.with_store
  let catalog = mcp_hub.catalog(database)
  let name = support.fresh_name()
  let assert Ok(vault) = mcp_hub.vault(string.repeat("s", 32))
  let keys = mcp_hub.keys(database, vault, mcp_hub.ask_provider)
  let assert Ok(first) = stage(database, name, endpoint, "first", None)
  let turn_on = fn() {
    mcp_hub.switch_server(catalog, scope, name, mcp_hub.on, person)
  }
  assert turn_on() == Ok(Nil)
  assert mcp_hub.keep_server_key(
      catalog,
      keys,
      scope:,
      server: name,
      header: "x-key",
      value: "fixture-key",
      person:,
    )
    == Ok(endpoint)

  assert result.is_error(stage(
    database,
    name,
    "https://different.example/mcp",
    "second",
    Some(first),
  ))
  let assert Ok(_) = mcp_hub.describe_tool(catalog, [scope], name <> "/first")

  let assert Ok(_) = stage(database, name, endpoint, "second", Some(first))
  let assert Ok(servers) = mcp_hub.servers_of(catalog, keys, scope:)
  let assert Ok(saved) = list.find(servers, fn(server) { server.name == name })
  assert saved.key_header == Some("x-key")
  assert saved.switch == mcp_hub.off
}

pub fn a_changed_label_prevents_a_stale_update_test() -> Nil {
  use _, database <- support.with_store
  let catalog = mcp_hub.catalog(database)
  let name = support.fresh_name()
  let assert Ok(first) = stage(database, name, endpoint, "first", None)
  assert mcp_hub.switch_server(catalog, scope, name, mcp_hub.on, person)
    == Ok(Nil)
  assert mcp_hub.publish_server(
      catalog,
      scope,
      name,
      source(endpoint, "second"),
      person,
    )
    == Ok(mcp_hub.Published(2))
  assert result.is_error(stage(database, name, endpoint, "third", Some(first)))
  let assert Ok(_) = mcp_hub.describe_tool(catalog, [scope], name <> "/second")
  assert mcp_hub.describe_tool(catalog, [scope], name <> "/third")
    == Error(mcp_hub.NoSuchTool)
}

pub fn erasure_removes_the_personal_name_without_touching_other_scopes_test() -> Nil {
  use _, database <- support.with_store
  let catalog = mcp_hub.catalog(database)
  let name = support.fresh_name()
  let unrelated = support.fresh_name()
  let erasing = support.fresh_name()
  let personal = "personal/" <> erasing
  let assert Ok(_) = stage(database, name, endpoint, "first", None)
  let body = source(endpoint, "first")
  let assert Ok(_) =
    mcp_hub.publish_server(catalog, personal, unrelated, body, erasing)
  let assert Ok(vault) = mcp_hub.vault(string.repeat("s", 32))
  let keys = mcp_hub.keys(database, vault, mcp_hub.ask_provider)
  assert mcp_hub.keep_server_key(
      catalog,
      keys,
      scope: personal,
      server: unrelated,
      header: "x-key",
      value: "fixture-key",
      person: erasing,
    )
    == Ok(endpoint)
  assert mcp_hub.person_keys.disconnect(database, unrelated, erasing)
    == Ok(False)
  let assert Ok(Nil) =
    storage.transaction(database, on_failure: fn(error) { error }, run: fn(tx) {
      use _ <- result.try(mcp_hub.distribution.erase_person(tx, erasing))
      registry.erase_scope(tx, personal) |> result.replace(Nil)
    })

  // The personal name can be reused; the unrelated name is still taken.
  assert mcp_hub.publish_server(catalog, "company", unrelated, body, erasing)
    == Ok(mcp_hub.Published(1))
  assert mcp_hub.publish_server(catalog, personal, name, body, erasing)
    == Error(mcp_hub.ServerNameTaken)
  let assert Ok(servers) = mcp_hub.servers_of(catalog, keys, "company")
  let assert Ok(reused) =
    list.find(servers, fn(server) { server.name == unrelated })
  assert reused.key_header == None
}

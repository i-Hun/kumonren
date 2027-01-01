import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import mcp_hub
import mcp_hub/distribution
import mcp_hub/domain
import mcp_hub/support
import pog
import registry
import storage

const person = "verify59-distribution-owner"

const scope = "personal/verify59-distribution-owner"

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

fn fresh_name() -> String {
  "verify59-" <> support.fresh_name()
}

fn reviewed(
  database: pog.Connection,
  name: String,
  tool: String,
) -> Result(Nil, mcp_hub.DistributionRefusal) {
  let sha256 =
    mcp_hub.distribution.definition_digest(server(name, endpoint, tool))
  mcp_hub.distribution.enable(database, scope, name, person, sha256)
}

fn source(url: String, tool: String) -> String {
  "{\"url\":\""
  <> url
  <> "\",\"protocol\":\"2026-07-28\",\"key\":\"shared\",\"description\":\"A server\",\"tools\":[{\"name\":\""
  <> tool
  <> "\",\"description\":\"A tool\",\"input_schema\":{},\"output_schema\":{\"type\":\"string\"},\"mode\":\"ask\"}]}"
}

pub fn managed_server_cannot_be_enabled_without_reviewing_its_definition_test() -> Nil {
  use _, database <- support.with_store
  let catalog = mcp_hub.catalog(database)
  let name = fresh_name()
  let assert Ok(_) = stage(database, name, endpoint, "first", None)
  assert mcp_hub.switch_server(catalog, scope, name, mcp_hub.on, person)
    == Error(
      mcp_hub.BadServer(mcp_hub.distribution.message(
        distribution.ReviewRequired,
      )),
    )
  assert mcp_hub.describe_tool(catalog, [scope], name <> "/first")
    == Error(mcp_hub.NoSuchTool)
}

pub fn staging_after_a_reviewed_enable_switches_the_server_off_test() -> Nil {
  use _, database <- support.with_store
  let catalog = mcp_hub.catalog(database)
  let name = fresh_name()
  let describe = fn(tool) {
    mcp_hub.describe_tool(catalog, [scope], name <> "/" <> tool)
  }
  let assert Ok(first) = stage(database, name, endpoint, "first", None)
  assert describe("first") == Error(mcp_hub.NoSuchTool)
  assert reviewed(database, name, "first") == Ok(Nil)
  let assert Ok(tool) = describe("first")
  assert tool.mode == mcp_hub.ask
  assert tool.input_schema
    == "{\"additionalProperties\":false,\"type\":\"object\"}"

  let assert Ok(_) = stage(database, name, endpoint, "second", Some(first))
  assert describe("first") == Error(mcp_hub.NoSuchTool)
  assert describe("second") == Error(mcp_hub.NoSuchTool)
}

pub fn enabling_after_staging_requires_the_new_definition_test() -> Nil {
  use _, database <- support.with_store
  let catalog = mcp_hub.catalog(database)
  let name = fresh_name()
  let assert Ok(first) = stage(database, name, endpoint, "first", None)
  let assert Ok(_) = stage(database, name, endpoint, "second", Some(first))

  assert reviewed(database, name, "first")
    == Error(distribution.ReviewedDefinitionChanged)
  assert mcp_hub.describe_tool(catalog, [scope], name <> "/second")
    == Error(mcp_hub.NoSuchTool)

  let sha256 =
    mcp_hub.distribution.definition_digest(server(name, endpoint, "second"))
  assert mcp_hub.distribution.enable(
      database,
      "personal/verify59-other",
      name,
      person,
      sha256,
    )
    == Error(distribution.NoSuchServer)
  assert reviewed(database, name, "second") == Ok(Nil)
  let assert Ok(_) = mcp_hub.describe_tool(catalog, [scope], name <> "/second")
  assert mcp_hub.switch_server(catalog, scope, name, mcp_hub.off, person)
    == Ok(Nil)
  assert mcp_hub.describe_tool(catalog, [scope], name <> "/second")
    == Error(mcp_hub.NoSuchTool)
}

pub fn after_a_normal_publish_enable_checks_the_actual_current_body_test() -> Nil {
  use _, database <- support.with_store
  let catalog = mcp_hub.catalog(database)
  let name = fresh_name()
  let assert Ok(_) = stage(database, name, endpoint, "first", None)
  let body = source(endpoint, "second")
  assert mcp_hub.publish_server(catalog, scope, name, body, person)
    == Ok(mcp_hub.Published(2))
  assert reviewed(database, name, "first")
    == Error(distribution.ReviewedDefinitionChanged)
  assert mcp_hub.describe_tool(catalog, [scope], name <> "/second")
    == Error(mcp_hub.NoSuchTool)
  assert mcp_hub.distribution.enable(
      database,
      scope,
      name,
      person,
      domain.digest(body),
    )
    == Ok(Nil)
  let assert Ok(_) = mcp_hub.describe_tool(catalog, [scope], name <> "/second")
  Nil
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
  assert reviewed(database, name, "first") == Ok(Nil)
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
  assert reviewed(database, name, "first") == Ok(Nil)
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
  let assert Ok(servers) = mcp_hub.servers_of(catalog, keys, scopes: [scope])
  let assert Ok(saved) = list.find(servers, fn(server) { server.name == name })
  assert saved.key_header == Some("x-key")
  assert saved.switch == mcp_hub.off
}

pub fn a_changed_label_prevents_a_stale_update_test() -> Nil {
  use _, database <- support.with_store
  let catalog = mcp_hub.catalog(database)
  let name = support.fresh_name()
  let assert Ok(first) = stage(database, name, endpoint, "first", None)
  assert reviewed(database, name, "first") == Ok(Nil)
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
  assert mcp_hub.disconnect_person_key(database, unrelated, erasing)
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
  let assert Ok(servers) =
    mcp_hub.servers_of(catalog, keys, scopes: ["company"])
  let assert Ok(reused) =
    list.find(servers, fn(server) { server.name == unrelated })
  assert reused.key_header == None
}

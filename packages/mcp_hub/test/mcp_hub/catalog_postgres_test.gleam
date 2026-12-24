//// The catalog on a real PostgreSQL, with its texts in the registry.

import gleam/int
import gleam/list
import gleam/string
import mcp_hub
import mcp_hub/support
import registry

const scope = "team/catalog-test"

fn body(tool: String) -> String {
  "{\"url\":\"http://server/mcp\",\"protocol\":\"2026-07-28\",\"description\":\"d\",\"tools\":[{\"name\":\""
  <> tool
  <> "\",\"description\":\"d\",\"input_schema\":{},\"mode\":\"allow\"}]}"
}

fn publish(catalog, name: String, tool: String) {
  mcp_hub.publish_server(
    catalog,
    scope:,
    name:,
    body: body(tool),
    person: "ada",
  )
}

fn has(catalog, name: String, tool: String) -> Bool {
  case mcp_hub.describe_tool(catalog, [scope], name <> "/" <> tool) {
    Ok(_) -> True
    Error(mcp_hub.NoSuchTool) -> False
    Error(refusal) -> panic as string.inspect(refusal)
  }
}

pub fn the_last_published_text_is_in_use_test() {
  use _, db <- support.with_store
  let catalog = mcp_hub.catalog(db)
  let name = support.fresh_name()
  assert !has(catalog, name, "one")
  assert publish(catalog, name, "one") == Ok(mcp_hub.Published(1))
  assert has(catalog, name, "one")
  assert publish(catalog, name, "one") == Ok(mcp_hub.Unchanged(1))
  assert publish(catalog, name, "two") == Ok(mcp_hub.Published(2))
  assert !has(catalog, name, "one")
  assert has(catalog, name, "two")
  // A rollback in the registry is a rollback here.
  let record = registry.Record(scope:, kind: registry.McpServer, name:)
  let assert Ok(registry.Done) =
    registry.move_label(
      registry.postgres(db),
      scopes: [scope],
      record:,
      label: "current",
      version: 1,
      seen: 2,
      person: "ada",
    )
  assert has(catalog, name, "one")
  assert publish(catalog, name, "two") == Ok(mcp_hub.Published(3))
}

pub fn a_name_belongs_to_one_scope_test() {
  use _, db <- support.with_store
  let catalog = mcp_hub.catalog(db)
  let name = support.fresh_name()
  let assert Ok(_) = publish(catalog, name, "one")
  assert mcp_hub.publish_server(catalog, "team/other", name, body("x"), "eve")
    == Error(mcp_hub.ServerNameTaken)
  assert has(catalog, name, "one")
  assert mcp_hub.describe_tool(catalog, ["team/other"], name <> "/one")
    == Error(mcp_hub.NoSuchTool)
}

pub fn a_server_that_is_off_is_absent_test() {
  use _, db <- support.with_store
  let catalog = mcp_hub.catalog(db)
  let name = support.fresh_name()
  let routed = fn() {
    let assert Ok(routes) = mcp_hub.routes(catalog, fn(_) { Nil })
    list.contains(routes, #(name, "http://server/mcp"))
  }
  assert mcp_hub.switch_server(catalog, name, False)
    == Error(mcp_hub.NoSuchServer)
  let assert Ok(_) = publish(catalog, name, "one")
  assert routed()
  assert mcp_hub.switch_server(catalog, name, False) == Ok(Nil)
  assert !routed()
  assert !has(catalog, name, "one")
  // A new version does not switch it on.
  let assert Ok(_) = publish(catalog, name, "two")
  assert !has(catalog, name, "two")
  assert mcp_hub.switch_server(catalog, name, True) == Ok(Nil)
  assert has(catalog, name, "two")
}

pub fn versions_published_at_once_do_not_mix_test() {
  use _, db <- support.with_store
  let catalog = mcp_hub.catalog(db)
  let name = support.fresh_name()
  let published =
    int.range(from: 1, to: 9, with: [], run: list.prepend)
    |> list.map(fn(number) {
      fn() { publish(catalog, name, "tool" <> int.to_string(number)) }
    })
    |> support.at_once
  let versions =
    list.filter_map(published, fn(outcome) {
      case outcome {
        Ok(mcp_hub.Published(version)) -> Ok(version)
        _ -> Error(Nil)
      }
    })
  assert list.sort(versions, int.compare) == [1, 2, 3, 4, 5, 6, 7, 8]
}

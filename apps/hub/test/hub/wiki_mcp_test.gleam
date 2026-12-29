//// A team can use only published read tools and the reader's own account.

import approval_rules
import gleam/bytes_tree
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/http/request
import gleam/http/response
import gleam/int
import gleam/json
import gleam/list
import gleam/string
import hub/autonomy
import hub/mcp/tools_support
import hub/wiki_mcp
import hub/wiki_mcp_support as source
import mcp_hub
import mist
import wiki_sources

const scope = "team/design"

pub fn a_source_needs_a_personal_key_and_two_unconditional_reads_test() -> Nil {
  use hub <- tools_support.hub_at(autonomy.Full, tools_support.Works, fn(_) {
    Nil
  })
  let url = "https://issues.example/mcp"
  let text = source.server(url)
  let publish = tools_support.publish(hub, _)
  let available = fn() {
    wiki_mcp.available(hub.context, scope, hub.server, "ann")
  }
  publish(text)
  assert available() == Error(wiki_mcp.Unavailable)
  source.connect(hub.context, hub.server, "ann", scope)
  let assert Ok(place) = available()
  assert !string.contains(place, url)
  assert wiki_mcp.available(hub.context, scope, hub.server, "bob")
    == Error(wiki_mcp.Unavailable)
  list.each(["wiki_changes", "wiki_access"], fn(name) {
    let field = "\"" <> name <> "\",\"mode\":\""
    publish(string.replace(text, field <> "allow", field <> "ask"))
    assert available() == Error(wiki_mcp.Unavailable)
    publish(text)
    let tool = hub.server <> "/" <> name
    assert approval_rules.put(hub.database, tool, ["sam"], "admin") == Ok(Nil)
    let answer = available()
    assert approval_rules.remove(hub.database, tool) == Ok(True)
    assert answer == Error(wiki_mcp.Unavailable)
  })
  publish(string.replace(text, "2026-07-28", "2025-11-25"))
  assert available() == Error(wiki_mcp.Unavailable)
  tools_support.text("allow")
  |> string.replace("http://crm/mcp", url)
  |> string.replace("\"find\"", "\"wiki_changes\"")
  |> string.replace("\"drop\"", "\"wiki_access\"")
  |> publish
  assert available() == Error(wiki_mcp.Unavailable)
  let catalog = mcp_hub.catalog(hub.database)
  let assert Ok(_) =
    mcp_hub.publish_server_for(
      catalog,
      "company",
      hub.server,
      text,
      mcp_hub.only_teams([scope]),
      "admin",
    )
  assert available() == Ok(place)
  assert wiki_mcp.available(hub.context, "team/other", hub.server, "ann")
    == Error(wiki_mcp.Unavailable)
  assert mcp_hub.switch_server(
      catalog,
      "company",
      hub.server,
      mcp_hub.off,
      "admin",
    )
    == Ok(Nil)
  assert available() == Error(wiki_mcp.Unavailable)
}

fn success(data: String) -> String {
  "{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{\"isError\":false,\"structuredContent\":"
  <> data
  <> "}}"
}

fn decision(item: String) -> String {
  let permit =
    success(
      "{\"allowed\":true,\"reader\":\"ann\",\"item\":\""
      <> item
      <> "\",\"version\":\"v1\"}",
    )
  case item {
    "reader-mismatch" -> string.replace(permit, "\"ann\"", "\"bob\"")
    "item-mismatch" -> string.replace(permit, item, "different")
    "not-boolean" -> string.replace(permit, "true", "\"true\"")
    "no-state" -> string.replace(permit, "\"isError\":false,", "")
    "error" -> string.replace(permit, "\"result\":", "\"error\":{},\"result\":")
    "rpc-id" -> string.replace(permit, "\"id\":1", "\"id\":2")
    "oversized" -> permit <> string.repeat(" ", 16_384)
    _ -> permit
  }
}

fn serve(seen: process.Subject(String)) -> String {
  let port = process.new_subject()
  let assert Ok(_) =
    mist.new(fn(incoming: request.Request(mist.Connection)) {
      process.send(seen, incoming.path)
      let assert Ok(req) = mist.read_body(incoming, 10_000)
      let assert Ok(name) =
        json.parse_bits(req.body, decode.at(["params", "name"], decode.string))
      assert request.get_header(req, "mcp-name") == Ok(name)
      assert request.get_header(req, "mcp-method") == Ok("tools/call")
      assert request.get_header(req, "mcp-protocol-version") == Ok("2026-07-28")
      let arg = fn(key) {
        let path = ["params", "arguments", key]
        let assert Ok(value) =
          json.parse_bits(req.body, decode.at(path, decode.string))
        value
      }
      let #(status, body) = case name {
        "wiki_access" -> {
          let item = arg("item")
          case item {
            "redirect" -> #(307, decision(item))
            _ -> #(200, decision(item))
          }
        }
        _ -> {
          assert name == "wiki_changes"
          assert json.parse_bits(
              req.body,
              decode.at(["params", "arguments", "limit"], decode.int),
            )
            == Ok(50)
          let op = case arg("cursor") {
            "good" -> "remove"
            _ -> "ignore"
          }
          let data =
            "{\"cursor\":\"next\",\"changes\":[{\"op\":\"remove\",\"item\":\"1\"},{\"op\":\""
            <> op
            <> "\",\"item\":\"2\"}]}"
          #(200, success(data))
        }
      }
      response.new(status)
      |> response.set_header("content-type", "application/json")
      |> response.set_header("location", "/elsewhere")
      |> response.set_body(mist.Bytes(bytes_tree.from_string(body)))
    })
    |> mist.port(0)
    |> mist.bind("127.0.0.1")
    |> mist.after_start(fn(number, _, _) { process.send(port, number) })
    |> mist.start
  let assert Ok(number) = process.receive(port, 5000)
  "http://localhost:" <> int.to_string(number) <> "/mcp"
}

pub fn only_a_complete_matching_decision_opens_the_page_test() -> Nil {
  use hub <- tools_support.hub(tools_support.Works)
  let seen = process.new_subject()
  let url = serve(seen)
  tools_support.publish(hub, source.server(url))
  source.connect(hub.context, hub.server, "ann", scope)
  let assert Ok(place) =
    wiki_mcp.available(hub.context, scope, hub.server, "ann")
  let allows = fn(item) {
    let page =
      wiki_sources.Page(
        1,
        scope,
        hub.server,
        "tracker",
        place,
        item,
        "v1",
        "Title",
        "",
        "https://issues.example/",
      )
    wiki_mcp.allowed(hub.context, "ann", page)
  }
  assert allows("good")
  assert process.receive(seen, 0) == Ok("/mcp")
  list.each(
    [
      "reader-mismatch", "item-mismatch", "not-boolean", "no-state", "error",
      "rpc-id", "oversized", "redirect",
    ],
    fn(item) {
      assert !allows(item) as item
      assert process.receive(seen, 0) == Ok("/mcp")
      assert process.receive(seen, 0) == Error(Nil)
    },
  )
  // Even after signing in at the new destination it cannot vouch for old items.
  tools_support.publish(hub, source.server(url <> "/moved"))
  source.connect(hub.context, hub.server, "ann", scope)
  assert !allows("good")
  assert process.receive(seen, 0) == Error(Nil)
}

pub fn an_unknown_change_invalidates_the_whole_batch_test() -> Nil {
  use hub <- tools_support.hub(tools_support.Works)
  tools_support.publish(hub, source.server(serve(process.new_subject())))
  source.connect(hub.context, hub.server, "ann", scope)
  let assert Ok(place) =
    wiki_mcp.available(hub.context, scope, hub.server, "ann")
  let changes = fn(cursor) {
    let job =
      wiki_sources.Job(1, scope, hub.server, "tracker", "ann", place, cursor, 1)
    wiki_mcp.changes(hub.context, job)
  }
  assert changes("good")
    == Ok(
      wiki_sources.Batch("next", [
        wiki_sources.Remove("1"),
        wiki_sources.Remove("2"),
      ]),
    )
  assert changes("bad") == Error(wiki_mcp.Unavailable)
}

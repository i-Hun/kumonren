//// A source that refuses the collector's key with HTTP 401: the next read gets a
//// new one, and the refused read is not made again.

import gleam/bytes_tree
import gleam/erlang/process.{type Subject}
import gleam/http/request
import gleam/http/response
import gleam/int
import gleam/list
import gleam/option.{Some}
import gleam/string
import hub/context.{type Context, Context, McpTools}
import hub/mcp/tools_support
import hub/wiki_mcp
import hub/wiki_mcp_support as source
import mcp_hub
import mist
import wiki_sources

const scope = "team/design"

pub fn a_refused_key_is_renewed_before_the_next_read_test() -> Nil {
  use context, job, sent, refreshed <- stand(401)
  assert wiki_mcp.changes(context, job) == Error(wiki_mcp.Unavailable)
  assert all(sent) == ["Bearer at-first"]
  assert all(refreshed) == []
  let assert Ok(_) = wiki_mcp.changes(context, job)
  assert all(sent) == ["Bearer at-second"]
  assert all(refreshed) == [Nil]
}

pub fn an_existing_job_does_not_renew_a_session_servers_key_test() -> Nil {
  use context, job, sent, refreshed <- stand(401)
  assert wiki_mcp.changes(context, job) == Error(wiki_mcp.Unavailable)
  let assert Some(tools) = context.mcp
  let assert Ok(tool) =
    mcp_hub.describe_tool(
      tools.catalog,
      ["company"],
      job.server <> "/wiki_changes",
    )
  let text = source.server(tool.about.url)
  let publish = fn(body) {
    let assert Ok(_) =
      mcp_hub.publish_server(
        tools.catalog,
        "company",
        job.server,
        body,
        "local",
      )
    Nil
  }
  publish(string.replace(text, "2026-07-28", "2025-11-25"))
  assert wiki_mcp.changes(context, job) == Error(wiki_mcp.Unavailable)
  assert all(refreshed) == []
  assert all(sent) == ["Bearer at-first"]
  publish(text)
  let assert Ok(_) = wiki_mcp.changes(context, job)
  assert all(refreshed) == [Nil]
  assert all(sent) == ["Bearer at-second"]
}

pub fn a_forbidden_read_leaves_the_key_test() -> Nil {
  use context, job, sent, refreshed <- stand(403)
  assert wiki_mcp.changes(context, job) == Error(wiki_mcp.Unavailable)
  assert wiki_mcp.changes(context, job) == Error(wiki_mcp.Unavailable)
  assert all(sent) == ["Bearer at-first", "Bearer at-first"]
  assert all(refreshed) == []
}

/// `ann` connected to a source that answers the key `at-first` with `status`.
fn stand(
  status: Int,
  run: fn(Context, wiki_sources.Job, Subject(String), Subject(Nil)) -> Nil,
) -> Nil {
  use hub <- tools_support.hub(tools_support.Works)
  let sent = process.new_subject()
  let refreshed = process.new_subject()
  tools_support.publish(hub, source.server(serve(sent, status)))
  let assert Ok(vault) = mcp_hub.vault(string.repeat("s", 32))
  let keys =
    mcp_hub.keys(hub.database, vault, fn(_, form) {
      let account = case list.key_find(form, "code") {
        Ok(_) -> "at-first"
        Error(Nil) -> {
          process.send(refreshed, Nil)
          "at-second"
        }
      }
      Ok(
        "{\"access_token\":\""
        <> account
        <> "\",\"token_type\":\"Bearer\",\"expires_in\":86400,\"refresh_token\":\"rt\"}",
      )
    })
  let assert Some(tools) = hub.context.mcp
  let context = Context(..hub.context, mcp: Some(McpTools(..tools, keys:)))
  source.connect(context, hub.server, "ann", scope)
  let assert Ok(place) = wiki_mcp.available(context, scope, hub.server, "ann")
  let job =
    wiki_sources.Job(1, scope, hub.server, "tracker", "ann", place, "good", 1)
  run(context, job, sent, refreshed)
}

fn serve(sent: Subject(String), status: Int) -> String {
  let port = process.new_subject()
  let assert Ok(_) =
    mist.new(fn(incoming: request.Request(mist.Connection)) {
      let assert Ok(key) = request.get_header(incoming, "authorization")
      process.send(sent, key)
      let #(status, body) = case key {
        "Bearer at-first" -> #(status, "")
        _ -> #(
          200,
          "{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{\"isError\":false,\"structuredContent\":{\"cursor\":\"next\",\"changes\":[]}}}",
        )
      }
      response.new(status)
      |> response.set_header("content-type", "application/json")
      |> response.set_body(mist.Bytes(bytes_tree.from_string(body)))
    })
    |> mist.port(0)
    |> mist.bind("127.0.0.1")
    |> mist.after_start(fn(number, _, _) { process.send(port, number) })
    |> mist.start
  let assert Ok(number) = process.receive(port, 5000)
  "http://localhost:" <> int.to_string(number) <> "/mcp"
}

fn all(log: Subject(a)) -> List(a) {
  case process.receive(log, 0) {
    Ok(one) -> [one, ..all(log)]
    Error(Nil) -> []
  }
}

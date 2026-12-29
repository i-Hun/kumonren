//// An MCP server that only takes a signed-in caller, and its provider, which
//// registers whoever asks. The server is a real one on a port; the provider is
//// a fake, as the hub takes only HTTPS addresses for it.

import gleam/bytes_tree
import gleam/erlang/process
import gleam/http/request.{type Request as HttpRequest}
import gleam/http/response
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/context.{type Context, Context, McpTools}
import mcp_hub
import mist

/// The key that the provider gives for a sign-in.
pub const key = "at-signed-in"

/// The hub with this provider in the place of the ones outside, and the address
/// of its server.
pub fn at(context: Context) -> #(Context, String) {
  let url = serve()
  let assert Some(tools) = context.mcp
  let ask = fn(_, _) {
    Ok("{\"access_token\":\"" <> key <> "\",\"token_type\":\"Bearer\"}")
  }
  let keys = mcp_hub.reaching(tools.keys, ask, web(url))
  #(Context(..context, mcp: Some(McpTools(..tools, keys:))), url)
}

fn web(url: String) -> mcp_hub.Web {
  fn(asked, body: Option(String)) {
    let answer = fn(status, text) { Ok(#(status, [], <<text:utf8>>)) }
    case asked, body {
      _, Some(_) if asked == url ->
        Ok(
          #(
            401,
            [
              #(
                "www-authenticate",
                "Bearer resource_metadata=\"https://meta.example/crm\"",
              ),
            ],
            <<>>,
          ),
        )
      "https://meta.example/crm", None ->
        answer(
          200,
          "{\"resource\":\""
            <> url
            <> "\",\"authorization_servers\":[\"https://login.example\"]}",
        )
      "https://login.example/.well-known/oauth-authorization-server", None ->
        answer(
          200,
          "{\"issuer\":\"https://login.example\",\"authorization_endpoint\":\"https://login.example/authorize\",\"token_endpoint\":\"https://login.example/token\",\"registration_endpoint\":\"https://login.example/register\",\"code_challenge_methods_supported\":[\"S256\"]}",
        )
      "https://login.example/register", Some(_) ->
        answer(201, "{\"client_id\":\"made-for-us\"}")
      _, _ -> answer(404, "")
    }
  }
}

fn serve() -> String {
  let port = process.new_subject()
  let assert Ok(_) =
    mist.new(fn(incoming: HttpRequest(mist.Connection)) {
      let assert Ok(incoming) = mist.read_body(incoming, 100_000)
      let body = string.inspect(incoming.body)
      let signed_in =
        request.get_header(incoming, "authorization") == Ok("Bearer " <> key)
      let #(status, reply) = case signed_in {
        False -> #(401, "")
        True ->
          case string.contains(body, "tools/list") {
            True -> #(
              200,
              "{\"jsonrpc\":\"2.0\",\"id\":2,\"result\":{\"tools\":[{\"name\":\"find\",\"description\":\"Finds\",\"inputSchema\":{\"type\":\"object\"}}]}}",
            )
            False -> #(
              200,
              "{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{\"protocolVersion\":\"2025-11-25\",\"capabilities\":{\"tools\":{}},\"serverInfo\":{\"name\":\"crm\",\"version\":\"1\"}}}",
            )
          }
      }
      response.new(status)
      |> response.set_header("content-type", "application/json")
      |> response.set_body(mist.Bytes(bytes_tree.from_string(reply)))
    })
    |> mist.after_start(fn(at, _, _) { process.send(port, at) })
    |> mist.port(0)
    |> mist.bind("127.0.0.1")
    |> mist.start
  let assert Ok(at) = process.receive(port, 5000)
  "http://localhost:" <> int.to_string(at) <> "/mcp"
}

/// The cookies of the browser after this answer: those it had, with what the
/// answer sets and without what it takes away.
pub fn cookies(had: String, answer: response.Response(body)) -> String {
  list.key_filter(answer.headers, "set-cookie")
  |> list.fold(string.split(had, "; "), fn(all, header) {
    let assert Ok(#(cookie, _)) = string.split_once(header <> ";", ";")
    let assert Ok(#(name, _)) = string.split_once(cookie, "=")
    let others =
      list.filter(all, fn(one) { !string.starts_with(one, name <> "=") })
    case string.contains(header, "Max-Age=0") {
      True -> others
      False -> list.append(others, [cookie])
    }
  })
  |> string.join("; ")
}

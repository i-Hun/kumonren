//// The configuration of agentgateway. Its guards are fixed here;
//// an installation only gives addresses, files and servers.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import mcp_hub/catalog.{type KeyOwner}

/// A server that the gateway can reach. Both texts are checked in `render`.
pub type Server {
  Server(
    name: String,
    url: String,
    key: KeyOwner,
    /// The header for its key, when the key comes with the request of the hub.
    key_header: Option(String),
  )
}

/// What an installation chooses. The files are only named, not read.
pub type Settings {
  Settings(
    port: Int,
    /// `host:port` of the decision channel of the hub, and the name in the
    /// certificate of the hub.
    hub: String,
    hub_name: String,
    /// PEM files as the gateway sees them: who signs the certificate of the
    /// hub, and the pair of the gateway.
    authority: String,
    certificate: String,
    key: String,
    /// The JSON Web Key Set of turn tokens.
    public_keys: String,
    issuer: String,
    audience: String,
    /// A PEM file as the gateway sees it, with everybody who may sign the
    /// certificate of a server. `None`: the authorities of its system.
    server_authorities: Option(String),
    servers: List(Server),
  )
}

/// How long the gateway waits for the hub. A later yes sends nothing.
const decision_time = "30s"

/// The gateway greets a server of 2025-11-25 before it asks the hub, so its key
/// comes in this header of the request. No server gets the header as it is.
const key_header = "x-kumonren-key"

/// The header that brings the key of a server to the gateway. The value names the
/// place: a gateway that still sends elsewhere, or for another kind of key, drops it.
pub fn key_for_gateway(
  server: catalog.Server,
  value: String,
) -> #(String, String) {
  #(key_header, digest(server.url, server.key) <> " " <> value)
}

/// A server that is not allowed. The gateway would refuse the whole file for it.
pub type Refusal {
  NameNotAllowed(server: String)
  AddressNotAllowed(server: String)
  NameTwice(server: String)
}

/// Names the server and never its address, which may hold a password.
pub fn refusal_to_string(refusal: Refusal) -> String {
  case refusal {
    NameNotAllowed(server:) | AddressNotAllowed(server:) | NameTwice(server:) ->
      "server " <> server <> " is not allowed"
  }
}

/// JSON text. One server that is not allowed refuses the whole file.
pub fn render(settings: Settings) -> Result(String, Refusal) {
  use _ <- result.try(
    list.try_fold(settings.servers, [], fn(before, server) {
      let Server(name:, url:, ..) = server
      use <- bool.guard(!catalog.valid_name(name), Error(NameNotAllowed(name)))
      use <- bool.guard(!catalog.valid_url(url), Error(AddressNotAllowed(name)))
      use <- bool.guard(list.contains(before, name), Error(NameTwice(name)))
      Ok([name, ..before])
    }),
  )
  Ok(write(settings))
}

fn write(settings: Settings) -> String {
  json.object([
    // Else its log of a request at the level `debug` shows the keys.
    #(
      "config",
      json.object([
        #("sensitiveHeaders", json.array([key_header], json.string)),
      ]),
    ),
    #("backends", json.array(settings.servers, backend(_, settings))),
    #(
      "mcp",
      json.object([
        #("port", json.int(settings.port)),
        // No session on `/mcp`: a turn never shares one.
        #("statefulMode", json.string("stateless")),
        #("prefixMode", json.string("always")),
        #("targets", json.array(settings.servers, target)),
        #("policies", policies(settings)),
      ]),
    ),
  ])
  |> json.to_string
  // The gateway fills in `$NAME` from its environment, also in this file.
  |> string.replace("$", "$$")
}

/// The gateway reads its configuration several times for one request, also while
/// a new one comes. An address inside a target is known there by its place in
/// the list, so a call could go to the server that took this place. A name made
/// from the address leads there or nowhere.
fn backend_name(server: Server) -> String {
  server.name <> "-" <> digest(server.url, server.key)
}

fn digest(url: String, key: KeyOwner) -> String {
  crypto.hash(crypto.Sha256, <<catalog.place(url, key):utf8>>)
  |> bit_array.base16_encode
  |> string.lowercase
  |> string.slice(0, 16)
}

fn backend(server: Server, settings: Settings) -> Json {
  let catalog.Address(transport:, host:, port:, ..) =
    catalog.address(server.url)
  let transformations = #("transformations", key_change(server))
  let policies = case transport {
    catalog.Encrypted -> {
      let root = case settings.server_authorities {
        Some(file) -> [#("root", json.string(file))]
        None -> []
      }
      [#("backendTLS", json.object(root)), transformations]
    }
    catalog.Plain -> [transformations]
  }
  json.object([
    #("name", json.string(backend_name(server))),
    #("host", json.string(host <> ":" <> int.to_string(port))),
    #("policies", json.object(policies)),
  ])
}

/// Puts the key where the server looks for it. The gateway sets no header for
/// `null`, and takes away what the client put there itself.
fn key_change(server: Server) -> Json {
  let set = case server.key_header {
    None -> []
    Some(header) -> {
      let given = "request.headers[\"" <> key_header <> "\"]"
      let mark = "\"" <> digest(server.url, server.key) <> " \""
      let value =
        given
        <> ".startsWith("
        <> mark
        <> ") ? "
        <> given
        <> ".stripPrefix("
        <> mark
        <> ") : null"
      [#("set", strings([#(header, value)], []))]
    }
  }
  let remove = #("remove", json.array([key_header], json.string))
  json.object([#("request", json.object([remove, ..set]))])
}

fn target(server: Server) -> Json {
  json.object([
    #("name", json.string(server.name)),
    #(
      "mcp",
      json.object([
        #("backend", json.string(backend_name(server))),
        #("path", json.string(catalog.address(server.url).path)),
      ]),
    ),
  ])
}

/// There is no `retry`: one with a condition can send a call several times.
///
/// The response header marks a call that passed `jwtAuth`, for the hub to tell a
/// 401 of a server from one of the gateway (`mcp_calls`). Seen with agentgateway
/// 1.8.1: it comes after `jwtAuth` only, not from a transformation of a backend;
/// a no of the guardrail, also a closed one, is a 200 with an MCP error.
fn policies(settings: Settings) -> Json {
  let admitted = strings([#("x-kumonren-mcp-admitted", "\"yes\"")], [])
  json.object([
    #(
      "transformations",
      json.object([#("response", json.object([#("set", admitted)]))]),
    ),
    #(
      "jwtAuth",
      strings([#("mode", "strict"), #("issuer", settings.issuer)], [
        #("audiences", json.array([settings.audience], json.string)),
        #("jwks", json.string(settings.public_keys)),
      ]),
    ),
    // The gateway does not ask about some methods, so all but calls end here.
    // On `/mcp` it checks itself that the header is the method of the body. It
    // also serves `/sse`, with sessions and without that check.
    #(
      "authorization",
      json.object([
        #(
          "rules",
          json.array(
            [
              "request.path == \"/mcp\"",
              "request.headers[\"mcp-method\"] == \"tools/call\"",
            ],
            fn(rule) { json.object([#("require", json.string(rule))]) },
          ),
        ),
      ]),
    ),
    #(
      "mcpGuardrails",
      json.object([#("processors", json.array([hub(settings)], fn(x) { x }))]),
    ),
  ])
}

/// Neither a name nor an address has a space or a quote.
fn routes(servers: List(Server)) -> String {
  list.map(servers, fn(server) {
    server.name <> "=" <> catalog.place(server.url, server.key)
  })
  |> string.join(" ")
}

fn hub(settings: Settings) -> Json {
  strings(
    [
      #("kind", "remote"),
      #("host", settings.hub),
      #("failureMode", "failClosed"),
    ],
    [
      #("methods", strings([#("*", "full")], [])),
      // The gateway takes the token out of the request, so the server never
      // gets it.
      #(
        "metadata",
        strings(
          [
            #("token", "jwt.rawToken.unredacted()"),
            // Where this file sends each server, so that the hub sees when its
            // catalog has moved on and gives no key for another address.
            #("routes", "'" <> routes(settings.servers) <> "'"),
          ],
          [],
        ),
      ),
      #(
        "policies",
        json.object([
          #("http", strings([#("requestTimeout", decision_time)], [])),
          #(
            "backendTLS",
            strings(
              [
                #("root", settings.authority),
                #("cert", settings.certificate),
                #("key", settings.key),
                #("hostname", settings.hub_name),
              ],
              [],
            ),
          ),
        ]),
      ),
    ],
  )
}

fn strings(
  texts: List(#(String, String)),
  others: List(#(String, Json)),
) -> Json {
  list.map(texts, fn(entry) { #(entry.0, json.string(entry.1)) })
  |> list.append(others)
  |> json.object
}

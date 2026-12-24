//// The configuration of agentgateway. Its guards are fixed here (ADR-0006);
//// an installation only gives addresses, files and servers.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/result
import gleam/string
import mcp_hub/catalog

/// A server that the gateway can reach. Both texts are checked in `render`.
pub type Server {
  Server(name: String, url: String)
}

/// A server from the pair of its name and address.
pub fn server(route: #(String, String)) -> Server {
  Server(name: route.0, url: route.1)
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
    servers: List(Server),
  )
}

/// How long the gateway waits for the hub. A later yes sends nothing.
const decision_time = "30s"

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
      let Server(name:, url:) = server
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
    #("backends", json.array(settings.servers, backend)),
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
  let digest =
    crypto.hash(crypto.Sha256, <<server.url:utf8>>)
    |> bit_array.base16_encode
    |> string.lowercase
    |> string.slice(0, 16)
  server.name <> "-" <> digest
}

fn backend(server: Server) -> Json {
  let catalog.Address(transport:, host:, port:, ..) =
    catalog.address(server.url)
  let policies = case transport {
    catalog.Encrypted -> [
      #("policies", json.object([#("backendTLS", json.object([]))])),
    ]
    catalog.Plain -> []
  }
  json.object([
    #("name", json.string(backend_name(server))),
    #("host", json.string(host <> ":" <> int.to_string(port))),
    ..policies
  ])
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
fn policies(settings: Settings) -> Json {
  json.object([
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
  list.map(servers, fn(server) { server.name <> "=" <> server.url })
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

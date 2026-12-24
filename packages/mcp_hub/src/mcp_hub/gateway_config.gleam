//// The configuration of agentgateway. Its guards are fixed here (ADR-0006);
//// an installation only gives addresses, files and servers.

import gleam/json.{type Json}
import gleam/list

pub type Server {
  /// The name has no underscore: the gateway ends it with one before the tool.
  Server(name: String, url: String)
}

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

/// Longer than the hub takes: a yes after it sends nothing.
const decision_time = "30s"

pub fn render(settings: Settings) -> String {
  json.object([
    #(
      "mcp",
      json.object([
        #("port", json.int(settings.port)),
        // No session: a turn never shares one, and each call is checked.
        #("statefulMode", json.string("stateless")),
        #("prefixMode", json.string("always")),
        #("targets", json.array(settings.servers, target)),
        #("policies", policies(settings)),
      ]),
    ),
  ])
  |> json.to_string
}

fn target(server: Server) -> Json {
  json.object([
    #("name", json.string(server.name)),
    #("mcp", json.object([#("host", json.string(server.url))])),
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
    // The gateway does not ask about some methods, so all others end here. It
    // checks itself that the header is the method of the body.
    #(
      "authorization",
      json.object([
        #(
          "rules",
          json.array(
            ["request.headers[\"mcp-method\"] == \"tools/call\""],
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
      #("metadata", strings([#("token", "jwt.rawToken.unredacted()")], [])),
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

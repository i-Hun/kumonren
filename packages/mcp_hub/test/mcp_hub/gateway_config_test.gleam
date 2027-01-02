//// The whole configuration of agentgateway is compared, so that a guard of
//// Check the gateway invariants: `failClosed`, the methods that it
//// asks about, the one path and method, no session and no `retry` anywhere.
//// On a real gateway a call was sent without each of the first three.

import gleam/dict
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import mcp_hub
import mcp_hub/catalog.{Personal, Shared, SignIn}
import mcp_hub/gateway_config.{
  AddressNotAllowed, NameNotAllowed, NameTwice, Server,
}

fn config(
  servers: List(#(String, String)),
) -> Result(String, mcp_hub.GatewayConfigRefusal) {
  list.map(servers, fn(server) {
    Server(server.0, server.1, key: Shared, key_header: None)
  })
  |> config_of
}

fn config_of(
  servers: List(mcp_hub.Route),
) -> Result(String, mcp_hub.GatewayConfigRefusal) {
  mcp_hub.gateway_config(
    port: 3000,
    hub: "hub:4443",
    hub_name: "hub",
    authority: "/certificates/ca.crt",
    certificate: "/certificates/gateway.crt",
    key: "/certificates/gateway.key",
    public_keys: "{\"keys\":[]}",
    issuer: "kumonren",
    audience: "kumonren.turn",
    server_authorities: None,
    servers:,
  )
}

pub fn the_guards_are_as_decided_test() -> Nil {
  let assert Ok(config) =
    config_of([
      Server("crm", "https://crm.example/mcp", key: Shared, key_header: None),
      Server("mail", "http://mail:8080/mcp", Shared, key_header: Some("x-key")),
    ])
  let assert Ok(expected) = json.parse(decided, decode.dynamic)
  assert json.parse(config, decode.dynamic) == Ok(expected)
}

const decided =
  "{
  \"config\": {\"sensitiveHeaders\": [\"x-kumonren-key\"]},
  \"backends\": [
    {
      \"name\": \"crm-e8ad9f978387f8f4\",
      \"host\": \"crm.example:443\",
      \"policies\": {
        \"backendTLS\": {},
        \"transformations\": {\"request\": {\"remove\": [\"x-kumonren-key\"]}}
      }
    },
    {
      \"name\": \"mail-6981a4d3052ca9d1\",
      \"host\": \"mail:8080\",
      \"policies\": {
        \"transformations\": {
          \"request\": {
            \"remove\": [\"x-kumonren-key\"],
            \"set\": {
              \"x-key\": \"request.headers[\\\"x-kumonren-key\\\"].startsWith(\\\"6981a4d3052ca9d1 \\\") ? request.headers[\\\"x-kumonren-key\\\"].stripPrefix(\\\"6981a4d3052ca9d1 \\\") : null\"
            }
          }
        }
      }
    }
  ],
  \"mcp\": {
    \"port\": 3000,
    \"statefulMode\": \"stateless\",
    \"prefixMode\": \"always\",
    \"targets\": [
      {
        \"name\": \"crm\",
        \"mcp\": {\"backend\": \"crm-e8ad9f978387f8f4\", \"path\": \"/mcp\"}
      },
      {
        \"name\": \"mail\",
        \"mcp\": {\"backend\": \"mail-6981a4d3052ca9d1\", \"path\": \"/mcp\"}
      }
    ],
    \"policies\": {
      \"transformations\": {
        \"response\": {\"set\": {\"x-kumonren-mcp-admitted\": \"\\\"yes\\\"\"}}
      },
      \"jwtAuth\": {
        \"mode\": \"strict\",
        \"issuer\": \"kumonren\",
        \"audiences\": [\"kumonren.turn\"],
        \"jwks\": \"{\\\"keys\\\":[]}\"
      },
      \"authorization\": {
        \"rules\": [{\"require\": \"request.path == \\\"/mcp\\\"\"}, {\"require\": \"request.headers[\\\"mcp-method\\\"] == \\\"tools/call\\\"\"}]
      },
      \"mcpGuardrails\": {
        \"processors\": [
          {
            \"kind\": \"remote\",
            \"host\": \"hub:4443\",
            \"failureMode\": \"failClosed\",
            \"methods\": {\"*\": \"full\"},
            \"metadata\": {\"token\": \"jwt.rawToken.unredacted()\", \"routes\": \"'crm=https://crm.example/mcp mail=http://mail:8080/mcp'\"},
            \"policies\": {
              \"http\": {\"requestTimeout\": \"30s\"},
              \"backendTLS\": {
                \"root\": \"/certificates/ca.crt\",
                \"cert\": \"/certificates/gateway.crt\",
                \"key\": \"/certificates/gateway.key\",
                \"hostname\": \"hub\"
              }
            }
          }
        ]
      }
    }
  }
}
"

pub fn a_name_that_would_stop_the_gateway_is_refused_test() -> Nil {
  let with = fn(names) {
    list.map(names, fn(name) { #(name, "http://server/mcp") }) |> config
  }
  let assert Ok(_) = with(["a", "crm-2", string.repeat("a", 63)])
  assert with(["crm", "mail", "crm"]) == Error(NameTwice("crm"))
  let bad = [
    "",
    "crm_eu",
    "Crm",
    "-crm",
    "crm-",
    "cr\nm",
    string.repeat("a", 64),
  ]
  use name <- list.each(bad)
  assert with(["crm", name]) == Error(NameNotAllowed(name))
}

/// The gateway reads `$$` as `$` and `$NAME` as a variable of its environment.
pub fn nothing_is_filled_in_from_the_environment_test() -> Nil {
  let assert Ok(config) =
    mcp_hub.gateway_config(
      port: 1,
      hub: "hub:1",
      hub_name: "$HOME",
      authority: "a",
      certificate: "b",
      key: "c",
      public_keys: "d",
      issuer: "e",
      audience: "f",
      server_authorities: None,
      servers: [],
    )
  assert string.contains(config, "\"$$HOME\"")
}

/// The file takes the place of the authorities of the gateway's system. It is for
/// every server with TLS, the check itself stays on.
pub fn the_authorities_of_servers_are_named_test() -> Nil {
  let assert Ok(config) =
    mcp_hub.gateway_config(
      port: 1,
      hub: "hub:1",
      hub_name: "hub",
      authority: "a",
      certificate: "b",
      key: "c",
      public_keys: "d",
      issuer: "e",
      audience: "f",
      server_authorities: Some("/gateway/authorities.pem"),
      servers: [
        Server("crm", "https://crm/mcp", key: Shared, key_header: None),
        Server("mail", "http://mail/mcp", key: Shared, key_header: None),
      ],
    )
  let tls =
    decode.optionally_at(["policies", "backendTLS"], [], {
      use options <- decode.map(decode.dict(decode.string, decode.string))
      dict.to_list(options)
    })
  assert json.parse(config, decode.at(["backends"], decode.list(tls)))
    == Ok([[#("root", "/gateway/authorities.pem")], []])
}

pub fn an_address_that_the_gateway_reads_differently_is_refused_test() -> Nil {
  assert config([#("crm", "http://crm/$HOME")])
    == Error(AddressNotAllowed("crm"))
  assert config([#("crm", "http://crm/' + '")])
    == Error(AddressNotAllowed("crm"))
}

pub fn an_address_keeps_its_port_and_path_test() -> Nil {
  let assert Ok(config) = config([#("crm", "http://crm/v1/tools")])
  assert string.contains(config, "\"host\":\"crm:80\"")
  assert string.contains(config, "\"path\":\"/v1/tools\"")
}

/// A mixed look at two configurations finds the same address under a name, or
/// nothing.
pub fn the_name_of_an_address_comes_from_the_address_test() -> Nil {
  let names = fn(url) {
    let assert Ok(config) = config([#("crm", url)])
    let assert Ok([name]) =
      json.parse(
        config,
        decode.at(["backends"], decode.list(decode.at(["name"], decode.string))),
      )
    name
  }
  assert names("http://a/mcp") == names("http://a/mcp")
  assert names("http://a/mcp") != names("http://b/mcp")
}

/// Else a server whose text now asks for the key of each person could still get
/// the shared one, which was on its way.
pub fn another_kind_of_key_is_another_place_test() -> Nil {
  let written = fn(key) {
    let mail =
      Server("mail", "http://mail:8080/mcp", key, Some("authorization"))
    let assert Ok(config) = config_of([mail])
    config
  }
  let mark = "startsWith(\\\"6981a4d3052ca9d1 "
  assert string.contains(written(Shared), mark)
  let personal =
    Personal(SignIn("https://a/start", "https://a/token", "k", "", False))
  assert !string.contains(written(personal), mark)
  let route = "mail=personal:http://mail:8080/mcp"
  assert string.contains(written(personal), route)
}

//// The whole configuration of agentgateway is compared, so that a guard of
//// ADR-0006 cannot change or go unseen: `failClosed`, the methods that it
//// asks about, the one allowed method, no session and no `retry` anywhere.
//// On a real gateway a call was sent without each of the first three.

import gleam/dynamic/decode
import gleam/json
import mcp_hub

pub fn the_guards_are_as_decided_test() {
  let config =
    mcp_hub.gateway_config(
      port: 3000,
      hub: "hub:4443",
      hub_name: "hub",
      authority: "/certificates/ca.crt",
      certificate: "/certificates/gateway.crt",
      key: "/certificates/gateway.key",
      public_keys: "{\"keys\":[]}",
      issuer: "kumoren",
      audience: "kumoren.turn",
      servers: [
        #("crm", "https://crm.example/mcp"),
        #("mail", "http://mail:8080/mcp"),
      ],
    )
  let assert Ok(expected) = json.parse(decided, decode.dynamic)
  assert json.parse(config, decode.dynamic) == Ok(expected)
}

const decided =
  "{
  \"mcp\": {
    \"port\": 3000,
    \"statefulMode\": \"stateless\",
    \"prefixMode\": \"always\",
    \"targets\": [
      {\"name\": \"crm\", \"mcp\": {\"host\": \"https://crm.example/mcp\"}},
      {\"name\": \"mail\", \"mcp\": {\"host\": \"http://mail:8080/mcp\"}}
    ],
    \"policies\": {
      \"jwtAuth\": {
        \"mode\": \"strict\",
        \"issuer\": \"kumoren\",
        \"audiences\": [\"kumoren.turn\"],
        \"jwks\": \"{\\\"keys\\\":[]}\"
      },
      \"authorization\": {
        \"rules\": [{\"require\": \"request.headers[\\\"mcp-method\\\"] == \\\"tools/call\\\"\"}]
      },
      \"mcpGuardrails\": {
        \"processors\": [
          {
            \"kind\": \"remote\",
            \"host\": \"hub:4443\",
            \"failureMode\": \"failClosed\",
            \"methods\": {\"*\": \"full\"},
            \"metadata\": {\"token\": \"jwt.rawToken.unredacted()\"},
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

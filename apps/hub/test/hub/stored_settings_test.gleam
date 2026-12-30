//// Secrets of the installation that stay in the secret store of the company,
//// from the names of their places in the environment to the settings of the hub.

import gleam/bytes_tree
import gleam/dict
import gleam/erlang/process
import gleam/http/request
import gleam/http/response
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/string
import hub/config
import hub/support
import mist
import secret_store.{NotRead}
import simplifile

const model = [#("KUMONREN_MODEL_KEY", "provider-key")]

const database = [
  #("DATABASE_URL", "postgres://hub:pw@db/kumonren"),
  #("DATABASE_DIRECT_URL", "postgres://hub:pw@direct/kumonren"),
]

const files = [
  #("KUMONREN_S3_ACCESS_KEY", "s3-key"),
  #("KUMONREN_S3_SECRET_KEY", "s3-secret"),
]

const sign_in = [
  #("KUMONREN_OIDC_CLIENT_SECRET", "client-secret"),
  #("KUMONREN_GRANT_SECRET", "grant-0123456789abcdef0123456789abcdef"),
  #("KUMONREN_SCIM_TOKEN", "scim-0123456789abcdef0123456789abcdef"),
]

/// A hub has one chat at most.
const chats = [
  [#("KUMONREN_MATTERMOST_TOKEN", "mattermost-token")],
  [
    #("KUMONREN_SLACK_APP_TOKEN", "xapp-1"),
    #("KUMONREN_SLACK_BOT_TOKEN", "xoxb-1"),
  ],
  [#("KUMONREN_TELEGRAM_TOKEN", "1234:telegram")],
  [#("KUMONREN_DISCORD_TOKEN", "MTIz.AbC_d.e-f")],
  [#("KUMONREN_TEAMS_APP_PASSWORD", "teams-password")],
  [
    #("KUMONREN_WHATSAPP_TOKEN", "whatsapp-token"),
    #("KUMONREN_WHATSAPP_APP_SECRET", "whatsapp-secret"),
    #("KUMONREN_WHATSAPP_VERIFY_TOKEN", "whatsapp-verify"),
  ],
]

/// What the settings need that is no secret.
const beside = [
  #("KUMONREN_PUBLIC_URL", "https://hub.example"),
  #("KUMONREN_OIDC_ISSUER", "https://login.example/realms/acme"),
  #("KUMONREN_OIDC_CLIENT_ID", "kumonren"),
]

fn beside_chat(secrets: List(#(String, String))) -> List(#(String, String)) {
  case secrets {
    [#("KUMONREN_MATTERMOST_TOKEN", _), ..] -> [
      #("KUMONREN_MATTERMOST_URL", "https://chat.example"),
    ]
    [#("KUMONREN_TEAMS_APP_PASSWORD", _), ..] -> [
      #("KUMONREN_TEAMS_APP_ID", "0f8fad5b-d9cb-469f-a165-70867728950e"),
      #("KUMONREN_TEAMS_TENANT_ID", "7c9e6679-7425-40de-944b-e07fc1f90ae7"),
    ]
    [#("KUMONREN_WHATSAPP_TOKEN", _), ..] -> [
      #("KUMONREN_WHATSAPP_PHONE_ID", "1234567890"),
    ]
    _ -> []
  }
}

pub fn the_secrets_of_the_installation_come_from_the_store_test() -> Nil {
  use chat <- list.each(chats)
  let secrets =
    list.flatten([
      model,
      database,
      files,
      sign_in,
      chat,
      [
        #("KUMONREN_TOKEN", support.access_token),
        #("KUMONREN_ENGINE_TOKEN", support.engine_token),
        #("KUMONREN_TURN_KEY", string.repeat("k", 32)),
      ],
    ])
  let plain = list.flatten([support.settings(), beside, beside_chat(chat)])
  let assert Ok(get) = secret_store.settings(moved(plain, secrets), apart: [])
  list.each(secrets, fn(secret) {
    let #(name, value) = secret
    assert get(name) == Some(value)
  })
  let assert Ok(found) = config.read(get)
  let assert Ok(expected) =
    dict.from_list(list.append(plain, secrets))
    |> support.reader
    |> config.read
  assert found.database_url == "postgres://hub:pw@db/kumonren"
  assert found.direct_url == "postgres://hub:pw@direct/kumonren"
  assert found.access_token == expected.access_token
  assert found.engine_token == expected.engine_token
  assert found.bucket == expected.bucket
  assert option.is_some(found.mattermost)
  assert option.is_some(found.company)
  // The pages of a personal installation see the same.
  assert found.setting("KUMONREN_MODEL_KEY") == Some("provider-key")
}

/// The hub does not start with less than its operator set.
pub fn a_secret_that_is_not_there_is_named_test() -> Nil {
  let place = "secret/data/kumonren/hub"
  let assert Error(problem) =
    moved(support.settings(), model)
    |> dict.insert("KUMONREN_TELEGRAM_TOKEN", "vault:" <> place <> "#gone")
    |> secret_store.settings(apart: [])
  assert problem
    == NotRead("KUMONREN_TELEGRAM_TOKEN", place <> " has no text field gone")
  assert config.describe(config.NotRead(problem))
    == "KUMONREN_TELEGRAM_TOKEN cannot be read from the secret store: "
    <> place
    <> " has no text field gone"
}

/// The environment with `secrets` in a stand-in of the store on this computer,
/// each under the name of its setting.
fn moved(
  plain: List(#(String, String)),
  secrets: List(#(String, String)),
) -> dict.Dict(String, String) {
  let token = "/tmp/" <> support.fresh("store-token")
  let assert Ok(Nil) = simplifile.write("hub-token", to: token)
  let fields =
    json.object(
      list.map(secrets, fn(secret) { #(secret.0, json.string(secret.1)) }),
    )
  let answer =
    json.object([#("data", json.object([#("data", fields)]))])
    |> json.to_string
  let port = process.new_subject()
  let assert Ok(_) =
    mist.new(fn(received) {
      let reply = case
        request.get_header(received, "x-vault-token"),
        received.path
      {
        Ok("hub-token"), "/v1/secret/data/kumonren/hub" -> #(200, answer)
        _, _ -> #(403, "")
      }
      response.new(reply.0)
      |> response.set_body(mist.Bytes(bytes_tree.from_string(reply.1)))
    })
    |> mist.port(0)
    |> mist.bind("127.0.0.1")
    |> mist.after_start(fn(number, _, _) { process.send(port, number) })
    |> mist.start
  let assert Ok(number) = process.receive(port, within: 5000)
  let places =
    list.map(secrets, fn(secret) {
      #(secret.0, "vault:secret/data/kumonren/hub#" <> secret.0)
    })
  list.flatten([
    plain,
    places,
    [
      #(secret_store.address_name, "http://127.0.0.1:" <> int.to_string(number)),
      #(secret_store.token_file_name, token),
    ],
  ])
  |> dict.from_list
}

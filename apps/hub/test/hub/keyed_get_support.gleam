import autonomy_store
import exception
import gleam/bit_array
import gleam/crypto
import gleam/dict
import gleam/json
import gleam/option.{None, Some}
import hub/approval_api
import hub/budget_setting
import hub/config
import hub/context.{type Context, Context}
import hub/keyed_get
import hub/support
import person_autonomy
import simplifile

pub const launcher = "launcher-0123456789abcdef0123456789abcdef"

pub const host = "api.example.com"

pub const setting = "KUMONREN_SANDBOX_GRANTS_FILE"

pub fn configured(run: fn(config.Config, String, String) -> Nil) -> Nil {
  let place = support.fresh("grants")
  let file = support.fresh("token")
  let secret = support.fresh("synthetic-bearer")
  let assert Ok(Nil) = simplifile.write(secret <> "\n", to: file)
  let assert Ok(Nil) = simplifile.write(grants(file), to: place)
  use <- exception.defer(fn() {
    assert simplifile.delete_all([place, file]) == Ok(Nil)
  })
  let values =
    dict.from_list([
      #(setting, place),
      #("KUMONREN_LAUNCHER_URL", "http://launcher"),
      #("LAUNCHER_TOKEN", launcher),
      ..support.settings()
    ])
  let assert Ok(settings) = config.read(support.reader(values))
  run(settings, file, secret)
}

pub fn grants(file: String) -> String {
  "[{\"key\":\"health\",\"host\":\"api.example.com\",\"methods\":[\"GET\"],\"paths\":[\"/status\"],\"people\":[\"local\"],\"teams\":[\"team/ops\"],\"token_file\":\""
  <> file
  <> "\"}]"
}

pub fn transport(client: keyed_get.Client, secret: String) -> keyed_get.Client {
  keyed_get.Client(
    ..client,
    resolve: fn(name) {
      assert name == host
      [[93, 184, 216, 34]]
    },
    send: fn(out: keyed_get.Outgoing) {
      assert out.url == "https://93.184.216.34/status"
      assert out.host == host
      assert out.token == secret
      Ok(#(204, None))
    },
  )
}

pub fn personal(run: fn(Context, String, support.Turn, String) -> Nil) -> Nil {
  use settings, _, secret <- configured
  use database <- support.with_database
  let assert Ok(Nil) = budget_setting.write(database, settings)
  let hub =
    Context(..context.build(database, settings, None), claim_seconds: 900)
  support.drain(hub)
  let name = support.fresh("sandbox")
  let hub =
    Context(..hub, keyed_get: transport(hub.keyed_get, secret))
    |> support.in_sandbox(name)
  let turn = support.claimed(hub, support.fresh("session"))
  run(hub, name, turn, secret)
}

pub fn choose_mode(
  hub: Context,
  turn: support.Turn,
  mode: person_autonomy.Mode,
) -> Nil {
  let assert Ok(#(person, session)) = approval_api.owner_of(hub, turn.id)
  assert autonomy_store.set_conversation(
      hub.database,
      person,
      session,
      Some(person_autonomy.Conversation(person_autonomy.Chosen(mode), None)),
    )
    == Ok(Nil)
}

pub fn finish(hub: Context, id: String) -> Int {
  let path = "/internal/v1/sandbox-operations/finish"
  support.send(
    hub,
    support.post(path, launcher, "op", [#("operation_id", json.string(id))]),
  ).0
}

pub fn admit(
  hub: Context,
  name: String,
  turn: support.Turn,
  action: String,
) -> String {
  let id = crypto.strong_random_bytes(16) |> bit_array.base16_encode
  let path = "/internal/v1/sandbox-operations/admit"
  let assert #(204, _) =
    support.send(
      hub,
      support.post(path, launcher, "op", [
        #("operation_id", json.string(id)),
        #("turn_id", json.string(turn.id)),
        #("token", json.string(turn.token)),
        #("sandbox", json.string(name)),
        #("action", json.string(action)),
      ]),
    )
  id
}

pub fn callback(
  hub: Context,
  bearer: String,
  turn: support.Turn,
  id: String,
  name: String,
  destination: String,
  resource: String,
) -> #(Int, String) {
  let path = "/internal/v1/sandbox-operations/keyed-get"
  support.send(
    hub,
    support.post(path, bearer, "call", [
      #("operation_id", json.string(id)),
      #("turn_id", json.string(turn.id)),
      #("token", json.string(turn.token)),
      #("sandbox", json.string(name)),
      #("key", json.string("health")),
      #("host", json.string(destination)),
      #("method", json.string("GET")),
      #("path", json.string(resource)),
    ]),
  )
}

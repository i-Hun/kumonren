import gleam/bit_array
import gleam/dict
import gleam/erlang/process
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/config
import hub/context.{Context}
import hub/keyed_get.{
  type Client, type Failure, type Reply, type Request, Client, Denied, Reply,
  Request,
}
import hub/keyed_get_support as fixture
import hub/support
import pog
import rights.{type SessionRight, SessionRight}
import simplifile

const request = Request("health", "api.example.com", "GET", "/status", None)

const status_only = Ok(Reply(204, None))

const local = SessionRight("local", None, [])

fn run_granted(
  client: Client,
  request: Request,
  right: SessionRight,
  hosts: Option(List(String)),
) -> Result(Reply, Failure) {
  keyed_get.run(client, request, right, hosts, fn() { Ok(keyed_get.Proceed) })
}

pub fn callback_needs_launcher_and_turn_proof_test() -> Nil {
  let db = pog.named_connection(process.new_name("unused"))
  let hub =
    Context(
      ..context.build(db, support.configuration(), None),
      launcher_token: Some(fixture.launcher),
      record: fn(_) { Ok(Nil) },
      refused_before: fn(_, _, _) { Ok(False) },
    )
  let turn = support.Turn("turn", "forged", "claim")
  let call = fixture.callback(
    hub,
    _,
    turn,
    "0123456789abcdef0123456789abcdef",
    "box",
    fixture.host,
    "/status",
  )
  assert call(support.engine_token).0 == 401
  assert call(fixture.launcher).0 == 401
}

pub fn a_stalled_resolver_cannot_outlive_the_dispatch_deadline_test() -> Nil {
  use settings, _, _ <- fixture.configured
  let started = process.new_subject()
  let client =
    Client(..settings.keyed_get, resolve: fn(_) {
      process.send(started, process.self())
      process.sleep_forever()
      []
    })
  let outcome =
    keyed_get.bounded(250, fn() { run_granted(client, request, local, None) })
  assert outcome == Error(keyed_get.Unavailable)
  let assert Ok(worker) = process.receive(started, 0)
  assert !process.is_alive(worker)
}

pub fn unreadable_grants_stop_startup_without_printing_the_path_test() -> Nil {
  let values =
    dict.from_list([#(fixture.setting, "absent-grants"), ..support.settings()])
  let assert Error(config.Invalid(name)) = config.read(support.reader(values))
  assert name == fixture.setting
}

pub fn person_or_current_team_can_use_a_named_key_test() -> Nil {
  use settings, file, secret <- fixture.configured
  let client = fixture.transport(settings.keyed_get, secret)
  assert run_granted(client, request, local, None) == status_only
  let team = SessionRight("alice", Some("team/ops"), ["team/ops"])
  assert run_granted(client, request, team, Some([fixture.host])) == status_only
  assert simplifile.write("rotated", to: file) == Ok(Nil)
  let rotated = fixture.transport(client, "rotated")
  assert run_granted(rotated, request, team, None) == status_only
  assert simplifile.write("wrong\r\nInjected: yes", to: file) == Ok(Nil)
  assert run_granted(rotated, request, team, None)
    == Error(keyed_get.Unavailable)
}

pub fn deny_before_dns_secret_and_transport_test() -> Nil {
  use settings, _, _ <- fixture.configured
  let client =
    Client(
      ..settings.keyed_get,
      resolve: fn(_) { panic as "resolved" },
      read: fn(_) { panic as "read" },
      send: fn(_) { panic as "sent" },
    )
  let run = fn(ask) { run_granted(client, ask, local, None) }
  assert run(Request(..request, host: "other.example.com")) == Error(Denied)
  assert run(Request(..request, key: "unknown")) == Error(Denied)
  assert run(Request(..request, method: "POST")) == Error(Denied)
  assert run(Request(..request, body: Some("{}"))) == Error(Denied)
  assert run(Request(..request, path: "/status/details")) == Error(Denied)
  assert run_granted(client, request, local, Some([])) == Error(Denied)
  // A rule stands for the host as the launcher reads it.
  let listed = fn(rule) {
    keyed_get.check(client, request, local, Some([rule])) |> result.is_ok
  }
  assert listed("*.example.com")
  assert !listed("*.example.org")
  assert !listed("api.example.com:8443")
  let others = [
    SessionRight("someone", None, ["team/ops"]),
    SessionRight("someone", Some("team/other"), ["team/other"]),
    SessionRight("service-id", Some("team/ops"), ["team/ops"]),
  ]
  list.each(others, fn(right) {
    assert run_granted(client, request, right, None) == Error(Denied)
  })
  let absent = support.configuration().keyed_get
  assert run_granted(absent, request, local, None) == Error(Denied)
  let private =
    Client(..client, resolve: fn(_) { [[93, 184, 216, 34], [127, 0, 0, 1]] })
  assert run_granted(private, request, local, None) == Error(Denied)
}

pub fn not_even_the_operator_can_grant_ambiguous_targets_test() -> Nil {
  let grant = fixture.grants("/run/secrets/health")
  let invalid = fn(from, to) {
    result.is_error(keyed_get.parse(string.replace(grant, from, to)))
  }
  assert invalid("GET", "CONNECT")
  assert invalid("[\"GET\"]", "[]")
  assert invalid(fixture.host, "api.example.com:443")
  assert invalid(fixture.host, "*.example.com")
  assert invalid(fixture.host, "api.example.com:8443")
  list.each(
    [
      "",
      "x",
      "//x",
      "/x//y",
      "/../x",
      "/./x",
      "/x/..",
      "/x?y",
      "/x#y",
      "/%2f",
      "/x\\\\y",
      "/a b",
      "/x*",
    ],
    fn(path) {
      assert invalid("/status", path)
    },
  )
}

pub fn a_granted_method_returns_only_the_named_fields_test() -> Nil {
  use settings, file, secret <- fixture.configured
  let assert Ok(grants) =
    fixture.grants(file)
    |> string.replace("[\"GET\"]", "[\"POST\"]")
    |> string.replace(
      "\"token_file\"",
      "\"response_fields\":[\"id\",\"items.name\"],\"token_file\"",
    )
    |> keyed_get.parse
  let answering = fn(body: String) {
    let client = fixture.transport(settings.keyed_get, secret)
    Client(..client, grants:, send: fn(out: keyed_get.Outgoing) {
      assert out.method == "POST"
      assert out.body == Some("{\"q\":1}")
      assert out.read_body
      Ok(#(201, Some(<<body:utf8>>)))
    })
  }
  let post = Request(..request, method: "POST", body: Some("{\"q\":1}"))
  let run = fn(body) { run_granted(answering(body), post, local, None) }
  assert run(
      "{\"id\":7,\"token\":\"x\",\"items\":[{\"name\":\"a\",\"key\":2}]}",
    )
    == Ok(Reply(201, Some("{\"id\":7,\"items\":[{\"name\":\"a\"}]}")))
  list.each(
    [
      "not json " <> secret,
      "{\"other\":1}",
      "{\"id\":\"" <> secret <> "\"}",
      "{\"id\":\"tail " <> string.drop_start(secret, 4) <> "\"}",
      "{\"id\":\"" <> bit_array.base64_encode(<<secret:utf8>>, True) <> "\"}",
      "{\"id\":\"" <> string.repeat("a", 9000) <> "\"}",
    ],
    fn(body) {
      assert run(body) == Ok(Reply(201, None))
    },
  )
  assert run_granted(answering("{}"), request, local, None) == Error(Denied)
}

/// Compose passes a setting that nobody gave as an empty text.
pub fn an_empty_setting_grants_nothing_test() -> Nil {
  let assert Ok(client) = keyed_get.read(fn(_) { Some("") })
  assert client.grants == []
}

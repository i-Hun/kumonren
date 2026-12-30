import gleam/bit_array
import gleam/bytes_tree
import gleam/dict
import gleam/erlang/process.{type Subject}
import gleam/http/request.{type Request}
import gleam/http/response
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleeunit
import mist
import secret_store.{Away, NotRead, Unfit, WrongSetting}
import simplifile

pub fn main() -> Nil {
  gleeunit.main()
}

/// What the stand-in was asked: method and path, the token and the body.
type Asked {
  Asked(what: String, token: Option(String), body: String)
}

/// Values that go only with their own secret need it once; the rest, of several
/// secrets, is read again to see that nothing changed meanwhile.
pub fn a_secret_of_values_that_stand_apart_is_read_once_test() -> Nil {
  let both = "{\"data\":{\"data\":{\"a\":\"1\",\"b\":\"2\"}}}"
  let #(address, log) = store(fn(_) { #(200, both) })
  use file <- with_file("held")
  let environment =
    dict.from_list([
      #(secret_store.address_name, address),
      #(secret_store.token_file_name, file),
      #("A", "vault:secret/data/now#a"),
      #("B", "vault:secret/data/now#b"),
      #("C", "vault:secret/data/before#a"),
      #("D", "vault:secret/data/other#a"),
      #("E", "vault:secret/data/more#b"),
    ])
  let read = fn(apart) {
    let assert Ok(get) = secret_store.settings(environment, apart:)
    assert list.map(["A", "B", "C", "D", "E"], get)
      == [Some("1"), Some("2"), Some("1"), Some("1"), Some("2")]
    list.map(asked(log), fn(one) {
      let assert Ok(name) = list.last(string.split(one.what, "/"))
      name
    })
  }
  assert read(["A", "B", "C"])
    == ["now", "before", "other", "more", "other", "more"]
  assert read(["A", "B", "C", "D"]) == ["now", "before", "other", "more"]
}

const secret = "/v1/secret/data/kumonren/hub"

/// Stands in for the store on this computer: `answer` gets the path.
fn store(answer: fn(String) -> #(Int, String)) -> #(String, Subject(Asked)) {
  let ports = process.new_subject()
  let log = process.new_subject()
  let assert Ok(_) =
    mist.new(fn(received: Request(mist.Connection)) {
      let assert Ok(whole) = mist.read_body(received, 10_000)
      let assert Ok(body) = bit_array.to_string(whole.body)
      let token =
        request.get_header(received, "x-vault-token") |> option.from_result
      process.send(
        log,
        Asked(
          string.inspect(received.method) <> " " <> received.path,
          token,
          body,
        ),
      )
      let #(status, reply) = answer(received.path)
      response.new(status)
      |> response.set_body(mist.Bytes(bytes_tree.from_string(reply)))
    })
    |> mist.port(0)
    |> mist.bind("127.0.0.1")
    |> mist.after_start(fn(number, _, _) { process.send(ports, number) })
    |> mist.start
  let assert Ok(number) = process.receive(ports, within: 5000)
  #("http://127.0.0.1:" <> int.to_string(number), log)
}

fn asked(log: Subject(Asked)) -> List(Asked) {
  case process.receive(log, 0) {
    Ok(one) -> [one, ..asked(log)]
    Error(Nil) -> []
  }
}

fn with_file(text: String, work: fn(String) -> value) -> value {
  let file = "/tmp/kumonren-store-" <> int.to_string(int.random(1_000_000_000))
  let assert Ok(Nil) = simplifile.write(text, to: file)
  let value = work(file)
  let assert Ok(Nil) = simplifile.delete(file)
  value
}

fn look(
  environment: List(#(String, String)),
  names: List(String),
) -> Result(List(Option(String)), secret_store.NotRead) {
  secret_store.settings(dict.from_list(environment), apart: [])
  |> result.map(list.map(names, _))
}

fn answering(kind: String) -> fn(String) -> #(Int, String) {
  fn(path) {
    case path {
      "/v1/auth/kubernetes/login" | "/v1/auth/clusters/one/login" -> #(
        200,
        "{\"auth\":{\"client_token\":\"given\",\"token_type\":\""
          <> kind
          <> "\"}}",
      )
      "/v1/auth/token/revoke-self" -> #(204, "")
      "/v1/secret/data/kumonren/other" -> #(
        200,
        "{\"data\":{\"data\":{\"key\":\"o-key\"}}}",
      )
      // Another value at each read, as in a rotation.
      "/v1/secret/data/kumonren/turning" -> #(
        200,
        "{\"data\":{\"data\":{\"key\":\""
          <> int.to_string(int.random(1_000_000_000))
          <> "\"}}}",
      )
      _ if path == secret -> #(
        200,
        "{\"data\":{\"data\":{\"model\":\"m-key\",\"url\":\"postgres://u:p@db/k\",\"empty\":\"\",\"number\":5}}}",
      )
      _ -> #(404, "{\"errors\":[]}")
    }
  }
}

const model = #("MODEL", "vault:secret/data/kumonren/hub#model")

pub fn a_setting_that_names_a_place_means_what_is_there_test() -> Nil {
  let #(address, log) = store(answering("service"))
  use file <- with_file("held\n")
  assert look(
      [
        #(secret_store.address_name, address),
        #(secret_store.token_file_name, file),
        model,
        #("DATABASE_URL", "vault:secret/data/kumonren/hub#url"),
        #("PLAIN", "as it is"),
      ],
      ["MODEL", "DATABASE_URL", "PLAIN", "UNSET"],
    )
    == Ok([Some("m-key"), Some("postgres://u:p@db/k"), Some("as it is"), None])
  // The token in the file is used as it is, and is not ended. One secret is
  // read once, so its fields are of one revision.
  let read = Asked("Get " <> secret, Some("held"), "")
  assert asked(log) == [read]
}

pub fn a_service_account_gets_a_token_that_ends_with_the_reading_test() -> Nil {
  let #(address, log) = store(answering("service"))
  use file <- with_file("a.b.c")
  let environment = [
    #(secret_store.address_name, address),
    #(secret_store.token_file_name, file),
    #(secret_store.role_name, "kumonren-hub"),
    model,
    #("URL", "vault:secret/data/kumonren/hub#url"),
  ]
  assert look(environment, ["MODEL"]) == Ok([Some("m-key")])
  let read = Asked("Get " <> secret, Some("given"), "")
  // One sign-in for all settings.
  assert asked(log)
    == [
      Asked(
        "Post /v1/auth/kubernetes/login",
        None,
        "{\"role\":\"kumonren-hub\",\"jwt\":\"a.b.c\"}",
      ),
      read,
      Asked("Post /v1/auth/token/revoke-self", Some("given"), "{}"),
    ]
}

pub fn values_of_several_secrets_are_read_twice_and_must_agree_test() -> Nil {
  let #(address, log) = store(answering("service"))
  use file <- with_file("held")
  let environment = fn(key) {
    [
      #(secret_store.address_name, address),
      #(secret_store.token_file_name, file),
      model,
      #("KEY", key),
    ]
  }
  let stable = "vault:secret/data/kumonren/other#key"
  assert look(environment(stable), ["MODEL", "KEY"])
    == Ok([Some("m-key"), Some("o-key")])
  assert list.length(asked(log)) == 4
  let turning = "vault:secret/data/kumonren/turning#key"
  let assert Error(secret_store.NotRead(_, why)) =
    look(environment(turning), ["KEY"])
  assert why == "a secret changed while the settings were read"
}

/// The store does not keep a batch token, so there is nothing to end.
pub fn a_key_of_a_server_is_read_with_a_sign_in_of_its_own_test() -> Nil {
  let #(address, log) = store(answering("batch"))
  use file <- with_file("a.b.c")
  let assert Ok(Some(store)) =
    [
      #(secret_store.address_name, address),
      #(secret_store.token_file_name, file),
      #(secret_store.role_name, "hub"),
      #(secret_store.auth_path_name, "clusters/one"),
    ]
    |> dict.from_list
    |> fn(values) {
      secret_store.from_settings(fn(name) {
        dict.get(values, name) |> option.from_result
      })
    }
  assert secret_store.read(store, "secret/data/kumonren/hub#model")
    == Ok("m-key")
  assert list.map(asked(log), fn(one) { one.what })
    == ["Post /v1/auth/clusters/one/login", "Get " <> secret]
  // A renewed service account token needs no restart.
  let assert Ok(Nil) = simplifile.write("next", to: file)
  let assert Ok(_) = secret_store.read(store, "secret/data/kumonren/hub#model")
  let assert [Asked(body:, ..), ..] = asked(log)
  assert body == "{\"role\":\"hub\",\"jwt\":\"next\"}"
}

pub fn a_refused_service_account_is_told_without_its_token_test() -> Nil {
  use status <- list.each([400, 403])
  let #(address, _) = store(fn(_) { #(status, "s3cret") })
  use file <- with_file("a.b.c")
  assert look(
      [
        #(secret_store.address_name, address),
        #(secret_store.token_file_name, file),
        #(secret_store.role_name, "hub"),
        model,
      ],
      [],
    )
    == Error(NotRead(
      "MODEL",
      "the store does not let our service account in at auth/kubernetes/login as the role hub: "
        <> int.to_string(status),
    ))
}

pub fn a_setting_that_cannot_be_read_is_named_test() -> Nil {
  let #(address, _) = store(answering("service"))
  use file <- with_file("held")
  let read = fn(place) {
    let assert Error(NotRead(name:, why:)) =
      look(
        [
          #(secret_store.address_name, address),
          #(secret_store.token_file_name, file),
          model,
          #("OTHER", "vault:" <> place),
        ],
        [],
      )
    assert name == "OTHER"
    why
  }
  assert read("secret/data/kumonren/hub#missing")
    == "secret/data/kumonren/hub has no text field missing"
  assert read("secret/data/kumonren/hub#number")
    == "secret/data/kumonren/hub has no text field number"
  // As a setting it would count as not set.
  assert read("secret/data/kumonren/hub#empty")
    == "secret/data/kumonren/hub has no text field empty"
  assert read("secret/data/gone#model")
    == "there is no secret at secret/data/gone, or it was deleted"
  assert string.starts_with(read("secret/hub#model"), "a place is")
}

pub fn a_place_without_a_store_is_no_value_test() -> Nil {
  let assert Error(NotRead(name: "MODEL", why:)) = look([model], ["MODEL"])
  assert string.contains(why, secret_store.address_name)
  let assert Error(NotRead(name: "MODEL", why:)) =
    look([model, #(secret_store.address_name, "https://vault.example")], [])
  assert string.contains(why, secret_store.token_file_name)
}

/// A store that is away, or set up wrongly, does not matter to a process that
/// needs nothing from it.
pub fn without_a_place_nobody_asks_the_store_test() -> Nil {
  assert look([#(secret_store.address_name, "wrong"), #("A", "b")], ["A"])
    == Ok([Some("b")])
}

pub fn the_settings_of_the_store_go_together_test() -> Nil {
  let read = fn(address, file, role, path, authorities) {
    let values =
      dict.from_list([
        #(secret_store.address_name, address),
        #(secret_store.token_file_name, file),
        #(secret_store.role_name, role),
        #(secret_store.auth_path_name, path),
        #(secret_store.authorities_name, authorities),
      ])
    secret_store.from_settings(fn(name) {
      dict.get(values, name) |> option.from_result
    })
    |> result.map(option.is_some)
  }
  let https = "https://vault.example:8200"
  assert read("", "", "", "", "") == Ok(False)
  assert read(https, "/t", "", "", "") == Ok(True)
  assert read(https, "/t", "hub", "", "") == Ok(True)
  assert read(https, "/t", "hub", "clusters/one", "") == Ok(True)
  assert read("http://127.0.0.1:8200", "/t", "", "", "") == Ok(True)
  assert read("", "/t", "", "", "")
    == Error(WrongSetting(secret_store.address_name))
  assert read("", "", "hub", "", "")
    == Error(WrongSetting(secret_store.address_name))
  assert read(https, "", "hub", "", "")
    == Error(WrongSetting(secret_store.token_file_name))
  assert read(https, "/t", "", "kubernetes", "")
    == Error(WrongSetting(secret_store.role_name))
  assert read(https, "/t", "hub", "../sys", "")
    == Error(WrongSetting(secret_store.auth_path_name))
  assert read(https, "/t", "", "", "/no/such/file")
    == Error(WrongSetting(secret_store.authorities_name))
  use wrong <- list.each([
    // The token would cross the network in clear text.
    "http://vault.example:8200", "https://vault.example/", "vault.example",
    "https://vault.example?a=b", "https://me:pw@vault.example", "https://",
  ])
  assert read(wrong, "/t", "", "", "")
    == Error(WrongSetting(secret_store.address_name))
}

pub fn a_place_is_a_path_of_the_engine_and_a_field_test() -> Nil {
  assert secret_store.place("secret/data/crm/prod#api_key")
    == Ok(secret_store.Place("secret/data/crm/prod", "api_key"))
  assert secret_store.place("kv/team/data/crm#token")
    == Ok(secret_store.Place("kv/team/data/crm", "token"))
  use wrong <- list.each([
    "", "secret/data/crm", "secret/data/crm#", "secret/crm#token",
    "data/crm#token", "/secret/data/crm#token", "secret/data/crm/#token",
    "secret/data/../sys#token", "secret/data/crm?version=1#token",
    "secret/data/a b#token", "secret/data/crm#a#b",
  ])
  let assert Error(Unfit(_)) = secret_store.place(wrong)
  Nil
}

fn answer(status: Int, body: String) -> Result(String, secret_store.Failure) {
  let #(address, _) = store(fn(_) { #(status, body) })
  use file <- with_file("held")
  read_at(address, file)
}

fn read_at(
  address: String,
  file: String,
) -> Result(String, secret_store.Failure) {
  let assert Ok(Some(store)) =
    secret_store.from_settings(fn(name) {
      case
        name == secret_store.address_name,
        name == secret_store.token_file_name
      {
        True, _ -> Some(address)
        _, True -> Some(file)
        _, _ -> None
      }
    })
  secret_store.read(store, "secret/data/crm#token")
}

pub fn an_answer_of_the_store_is_a_secret_a_wait_or_a_fault_test() -> Nil {
  assert answer(200, "{\"data\":{\"data\":{\"token\":\"k\"}}}") == Ok("k")
  use status <- list.each([408, 429, 500, 502, 503])
  assert answer(status, "") == Error(Away)
}

pub fn a_fault_repeats_nothing_of_the_answer_test() -> Nil {
  assert answer(200, "{\"data\":{\"data\":{\"other\":\"s3cret\"}}}")
    == Error(Unfit("secret/data/crm has no text field token"))
  assert answer(404, "{\"errors\":[]}")
    == Error(Unfit("there is no secret at secret/data/crm, or it was deleted"))
  assert answer(403, "s3cret")
    == Error(Unfit("the store does not let our token read secret/data/crm"))
  assert answer(307, "")
    == Error(Unfit("the store answers 307 for secret/data/crm"))
}

pub fn no_answer_is_a_wait_and_no_token_is_a_fault_test() -> Nil {
  {
    use file <- with_file("t\n")
    assert read_at("http://127.0.0.1:1", file) == Error(Away)
  }
  assert read_at("http://127.0.0.1:1", "/no/such/file")
    == Error(Unfit("the file with the token for the store holds none"))
}

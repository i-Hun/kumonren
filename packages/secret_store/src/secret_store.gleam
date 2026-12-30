//// Reads secrets of the installation where a company keeps them: the key-value
//// engine of version 2 over the HTTP API of HashiCorp Vault or OpenBao. No copy
//// of a secret stays here.

import ffi
import gleam/bit_array
import gleam/bool
import gleam/dict.{type Dict}
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/uri
import secret_store/together
import simplifile

pub type Failure {
  /// No answer, or the store says to try again, as a sealed one does.
  Away
  /// Trying again does not help. The words hold nothing that the store gave.
  Unfit(why: String)
}

/// The path of the HTTP API after `/v1/` and one field of the secret there.
pub type Place {
  Place(path: String, field: String)
}

/// Where the store is and how we sign in to it. It holds no token.
pub opaque type Store {
  Store(
    address: String,
    /// Read at each use, so that whoever renews the token only writes the file.
    token_file: String,
    kubernetes: Option(Kubernetes),
    authorities: ffi.Authorities,
  )
}

/// The file then holds the token of our service account, and the store gives its
/// own token for it. `path` is where this way to sign in is mounted.
type Kubernetes {
  Kubernetes(role: String, path: String)
}

/// The setting that is wrong or missing.
pub type WrongSetting {
  WrongSetting(name: String)
}

/// The setting whose value could not be read from the store.
pub type NotRead {
  NotRead(name: String, why: String)
}

pub const address_name = "KUMONREN_VAULT_ADDR"

pub const token_file_name = "KUMONREN_VAULT_TOKEN_FILE"

/// The role of the store for our service account. Without it the file holds a
/// token of the store itself.
pub const role_name = "KUMONREN_VAULT_ROLE"

pub const auth_path_name = "KUMONREN_VAULT_AUTH_PATH"

/// A PEM file with authorities that may sign the certificate of the store,
/// beside those of the system.
pub const authorities_name = "KUMONREN_VAULT_AUTHORITIES"

/// A person waits, and the gateway has a time limit of its own.
const timeout_ms = 5000

/// Bytes of an answer.
const reply_limit = 100_000

const length_limit = 512

const path_characters =
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_./"

/// Nothing set means no store. An empty value counts as not set, because Compose
/// passes those.
pub fn from_settings(
  get: fn(String) -> Option(String),
) -> Result(Option(Store), WrongSetting) {
  let value = fn(name) { get(name) |> option.unwrap("") }
  let address = value(address_name)
  let others = [token_file_name, role_name, auth_path_name, authorities_name]
  use <- bool.guard(address == "", case list.all(others, is_empty(value, _)) {
    True -> Ok(None)
    False -> Error(WrongSetting(address_name))
  })
  use <- bool.guard(!private(address), Error(WrongSetting(address_name)))
  let token_file = value(token_file_name)
  use <- bool.guard(token_file == "", Error(WrongSetting(token_file_name)))
  use kubernetes <- result.try(case value(role_name), value(auth_path_name) {
    "", "" -> Ok(None)
    "", _ -> Error(WrongSetting(role_name))
    role, "" -> Ok(Some(Kubernetes(role:, path: "kubernetes")))
    role, path ->
      case is_path(path) {
        True -> Ok(Some(Kubernetes(role:, path:)))
        False -> Error(WrongSetting(auth_path_name))
      }
  })
  use authorities <- result.map(case value(authorities_name) {
    "" -> Ok(ffi.trust.system)
    file ->
      simplifile.read_bits(file)
      |> result.replace_error(WrongSetting(authorities_name))
      |> result.try(fn(pem) {
        ffi.trust.from_pem(pem)
        |> result.replace_error(WrongSetting(authorities_name))
      })
  })
  Some(Store(address:, token_file:, kubernetes:, authorities:))
}

fn is_empty(value: fn(String) -> String, name: String) -> Bool {
  value(name) == ""
}

/// `https`, or `http` that does not leave this computer, for a proxy of the store
/// such as Vault Agent: a token must not cross a network in clear text.
fn private(address: String) -> Bool {
  case uri.parse(address) {
    Ok(uri.Uri(
      scheme: Some(scheme),
      userinfo: None,
      host: Some(host),
      query: None,
      fragment: None,
      ..,
    )) ->
      host != ""
      && !string.ends_with(address, "/")
      && case scheme {
        "https" -> True
        "http" -> list.contains(["localhost", "127.0.0.1", "::1"], host)
        _ -> False
      }
    _ -> False
  }
}

/// The settings of a process, given its environment. A value `vault:PLACE`, such
/// as `vault:secret/data/kumonren/hub#model_key`, means what the store holds
/// there now. Without such a value nobody asks the store. The names in `apart`
/// are used only with others of their own secret, which is read once for them.
pub fn settings(
  environment: Dict(String, String),
  apart apart: List(String),
) -> Result(fn(String) -> Option(String), NotRead) {
  let get = fn(name) { dict.get(environment, name) |> option.from_result }
  let elsewhere =
    dict.to_list(environment)
    |> list.filter_map(fn(variable) {
      case variable {
        #(name, "vault:" <> place) -> Ok(#(name, place))
        _ -> Error(Nil)
      }
    })
    |> list.sort(fn(one, other) { string.compare(one.0, other.0) })
  case elsewhere {
    [] -> Ok(get)
    [#(first, _), ..] ->
      {
        use store <- result.try(case from_settings(get) {
          Ok(Some(store)) -> Ok(store)
          Ok(None) -> Error(NotRead(first, address_name <> " is not set"))
          Error(WrongSetting(name:)) ->
            Error(NotRead(first, name <> " is missing or wrong"))
        })
        use document <- signed_in(store, fn(failure) {
          NotRead(first, failure_to_string(failure))
        })
        together.values(apart, elsewhere, parsed, document, fn(body, one) {
          field_of(body, one.path, one.field)
        })
        |> result.map(dict.merge(environment, _))
        |> result.map_error(fn(refused) {
          let #(name, why) = together.told(refused, first, failure_to_string)
          NotRead(name, why)
        })
      }
      |> result.map(fn(values) {
        fn(name) { dict.get(values, name) |> option.from_result }
      })
  }
}

/// Every read asks the store: a secret that changed there is in use at once.
pub fn read(store: Store, text: String) -> Result(String, Failure) {
  use document <- signed_in(store, fn(failure) { failure })
  use Place(path:, field:) <- result.try(place(text))
  use body <- result.try(document(path))
  field_of(body, path, field)
}

pub fn failure_to_string(failure: Failure) -> String {
  case failure {
    Away -> "the secret store does not answer"
    Unfit(why:) -> why
  }
}

/// For the log of a start that failed.
pub fn not_read_to_string(failure: NotRead) -> String {
  failure.name <> " cannot be read from the secret store: " <> failure.why
}

/// `work` gets what reads the secret at one path. A token that the store made
/// for us ends with the work.
fn signed_in(
  store: Store,
  refused: fn(Failure) -> error,
  work: fn(fn(String) -> Result(BitArray, Failure)) -> Result(value, error),
) -> Result(value, error) {
  use held <- result.try(
    token_in(store.token_file) |> result.map_error(refused),
  )
  case store.kubernetes {
    None -> work(document_at(store, held, _))
    Some(way) -> {
      use #(token, kept) <- result.try(
        log_in(store, way, held) |> result.map_error(refused),
      )
      let done = work(document_at(store, token, _))
      // The store does not keep a batch token, and refuses to revoke one. When a
      // revocation fails, the token still ends at the time that its role says.
      let _ = case kept {
        True ->
          ask(store, "auth/token/revoke-self", Some(token), posted("{}"))
          |> result.replace(Nil)
        False -> Ok(Nil)
      }
      done
    }
  }
}

fn token_in(file: String) -> Result(String, Failure) {
  let none = Unfit("the file with the token for the store holds none")
  use text <- result.try(simplifile.read(file) |> result.replace_error(none))
  case string.trim(text) {
    "" -> Error(none)
    token -> Ok(token)
  }
}

/// The token of the store, and whether the store keeps it.
fn log_in(
  store: Store,
  way: Kubernetes,
  service_account: String,
) -> Result(#(String, Bool), Failure) {
  let form =
    json.object([
      #("role", json.string(way.role)),
      #("jwt", json.string(service_account)),
    ])
    |> json.to_string
  let path = "auth/" <> way.path <> "/login"
  use #(status, body) <- result.try(ask(store, path, None, posted(form)))
  let decoder = {
    use token <- decode.field("client_token", decode.string)
    use kind <- decode.optional_field("token_type", "service", decode.string)
    decode.success(#(token, kind != "batch"))
  }
  case status {
    200 ->
      json.parse_bits(body, decode.at(["auth"], decoder))
      |> result.replace_error(Unfit("the store gave no token at " <> path))
    _ ->
      Error(refusal(
        status,
        "the store does not let our service account in at "
          <> path
          <> " as the role "
          <> way.role
          <> ": "
          <> int.to_string(status),
      ))
  }
}

fn posted(body: String) -> ffi.HttpMethod {
  ffi.HttpPost("application/json", <<body:utf8>>)
}

fn ask(
  store: Store,
  path: String,
  token: Option(String),
  method: ffi.HttpMethod,
) -> Result(#(Int, BitArray), Failure) {
  let headers = [
    // A proxy of the store may refuse a request without it.
    #("x-vault-request", "true"),
    #("connection", "close"),
  ]
  let headers = case token {
    Some(token) -> [#("x-vault-token", token), ..headers]
    None -> headers
  }
  let reply =
    ffi.http_trusting(
      store.authorities,
      method,
      store.address <> "/v1/" <> path,
      headers,
      timeout_ms,
    )
  case reply {
    Ok(#(status, _, body)) ->
      case bit_array.byte_size(body) > reply_limit {
        True -> Error(Unfit("the answer for " <> path <> " is too long"))
        False -> Ok(#(status, body))
      }
    Error(ffi.HttpTls) -> Error(Unfit("TLS with the store was refused"))
    Error(ffi.HttpTimeout)
    | Error(ffi.HttpUnreachable)
    | Error(ffi.HttpBroken) -> Error(Away)
  }
}

fn document_at(
  store: Store,
  token: String,
  path: String,
) -> Result(BitArray, Failure) {
  use #(status, body) <- result.try(ask(store, path, Some(token), ffi.HttpGet))
  case status {
    200 -> Ok(body)
    403 -> Error(Unfit("the store does not let our token read " <> path))
    404 ->
      Error(Unfit("there is no secret at " <> path <> ", or it was deleted"))
    _ ->
      Error(refusal(
        status,
        "the store answers " <> int.to_string(status) <> " for " <> path,
      ))
  }
}

fn field_of(
  body: BitArray,
  path: String,
  field: String,
) -> Result(String, Failure) {
  case
    json.parse_bits(body, decode.at(["data", "data", field], decode.string))
  {
    Ok("") | Error(_) -> Error(Unfit(path <> " has no text field " <> field))
    Ok(value) -> Ok(value)
  }
}

/// A sealed store answers 503.
fn refusal(status: Int, why: String) -> Failure {
  case status == 408 || status == 429 || status >= 500 {
    True -> Away
    False -> Unfit(why)
  }
}

fn parsed(text: String) -> Result(#(String, String), Failure) {
  place(text) |> result.map(fn(found) { #(found.path, found.field) })
}

/// `secret/data/crm#token`. Only the key-value engine of version 2, whose paths
/// have `data` after the name of the engine. No step up and no query.
pub fn place(text: String) -> Result(Place, Failure) {
  let wrong =
    Error(Unfit(
      "a place is the path of a key-value secret of version 2 and a field, "
      <> "as in secret/data/crm#token",
    ))
  use <- bool.guard(string.length(text) > length_limit, wrong)
  case string.split(text, "#") {
    [path, field] ->
      case
        field != ""
        && is_path(path)
        && list.contains(list.drop(string.split(path, "/"), 1), "data")
      {
        True -> Ok(Place(path:, field:))
        False -> wrong
      }
    _ -> wrong
  }
}

fn is_path(path: String) -> Bool {
  list.all(string.to_graphemes(path), string.contains(path_characters, _))
  && !list.any(string.split(path, "/"), list.contains(["", ".", ".."], _))
}

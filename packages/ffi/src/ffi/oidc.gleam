//// The part of the bridge that speaks the language of `oidcc`, the OpenID
//// Connect client of the Erlang Ecosystem Foundation. It checks every token
//// itself; here its answers only become typed values. A detail is only the name
//// of a failure: the values beside it may hold tokens and personal fields.

import exception
import ffi/application
import ffi/oidc_options
import gleam/bool
import gleam/dict.{type Dict}
import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode.{type Decoder}
import gleam/erlang/atom.{type Atom}
import gleam/erlang/process.{type Pid}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

/// One client of one provider. Three functions give the caller its own type of
/// failure.
pub opaque type Client(failure) {
  Client(
    name: String,
    id: String,
    secret: String,
    redirect_uri: String,
    issuer: String,
    timeout_ms: Int,
    refused: fn(String) -> failure,
    untrusted: fn(String) -> failure,
    unanswered: fn(String) -> failure,
  )
}

/// What the provider says about a person, after `oidcc` checked the signature,
/// issuer, audience and time of the token. `claims` are the claims whose value
/// is a text, by name.
pub type Confirmed {
  Confirmed(
    subject: String,
    claims: Dict(String, String),
    verified_email: Option(String),
    refresh_token: Option(String),
  )
}

/// Why nothing keeps the settings of the provider. A provider that does not
/// answer is no such failure.
pub type StartFailure {
  LibraryNotStarted(application.Failure)
  WorkerNotStarted(reason: Dynamic)
}

/// The reason as Erlang wrote it, for the log.
pub fn start_failure_to_string(failure: StartFailure) -> String {
  case failure {
    LibraryNotStarted(failure) -> application.failure_to_string(failure)
    WorkerNotStarted(reason:) -> string.inspect(reason)
  }
}

/// `name` is the one that `start` got; it becomes an atom.
///
/// - `refused`: the provider answered with an error of OAuth, such as
///   `invalid_grant`.
/// - `untrusted`: its answer did not pass a check.
/// - `unanswered`: no answer, or none that says yes or no.
pub fn client(
  name name: String,
  id id: String,
  secret secret: String,
  redirect_uri redirect_uri: String,
  issuer issuer: String,
  timeout_ms timeout_ms: Int,
  refused refused: fn(String) -> failure,
  untrusted untrusted: fn(String) -> failure,
  unanswered unanswered: fn(String) -> failure,
) -> Client(failure) {
  Client(
    name:,
    id:,
    secret:,
    redirect_uri:,
    issuer:,
    timeout_ms:,
    refused:,
    untrusted:,
    unanswered:,
  )
}

/// Loads the settings and keys of the provider and keeps them fresh. It starts
/// without the provider and tries again until it answers.
pub fn start(
  name name: String,
  issuer issuer: String,
  timeout_ms timeout_ms: Int,
  clock_skew_seconds clock_skew_seconds: Int,
) -> Result(Pid, StartFailure) {
  use _ <- result.try(
    application.start(["oidcc"]) |> result.map_error(LibraryNotStarted),
  )
  set_env(
    atom.create("oidcc"),
    atom.create("max_clock_skew"),
    clock_skew_seconds,
  )
  start_worker(
    oidc_options.named([
      #(
        "name",
        dynamic.array([
          atom.to_dynamic(atom.create("local")),
          atom.to_dynamic(atom.create(name)),
        ]),
      ),
      #("issuer", dynamic.string(issuer)),
      #("backoff_type", atom.to_dynamic(atom.create("random_exponential"))),
      #(
        "provider_configuration_opts",
        oidc_options.named([
          #("request_opts", oidc_options.request_options(timeout_ms, issuer)),
          #(
            "quirks",
            oidc_options.named([
              #("document_overrides", oidc_options.always_known()),
            ]),
          ),
        ]),
      ),
    ]),
  )
  |> result.map_error(WorkerNotStarted)
}

/// The address of the provider where the person signs in. The provider has to
/// return `state` and prove that it saw `nonce`; `verifier` is for PKCE. `others`
/// are more parameters of the request. `oidcc` puts them also into a request that
/// it pushes to the provider or signs.
pub fn sign_in_url(
  client: Client(failure),
  scopes: List(String),
  state: String,
  nonce: String,
  verifier: String,
  others: List(#(String, String)),
) -> Result(String, failure) {
  use <- apart(client)
  create_redirect_url(
    atom.create(client.name),
    client.id,
    client.secret,
    oidc_options.named([
      #("redirect_uri", dynamic.string(client.redirect_uri)),
      #("scopes", dynamic.list(list.map(scopes, dynamic.string))),
      #("state", dynamic.string(state)),
      #("nonce", dynamic.string(nonce)),
      #("pkce_verifier", dynamic.string(verifier)),
      #(
        "url_extension",
        dynamic.list(
          list.map(others, fn(other) {
            dynamic.array([dynamic.string(other.0), dynamic.string(other.1)])
          }),
        ),
      ),
      #("preferred_auth_methods", oidc_options.secret_methods()),
      #("request_opts", request_opts(client)),
    ]),
  )
  |> result.map_error(failure(client, _))
  |> result.try(fn(address) {
    let bytes = iolist_to_binary(address)
    oidc_options.browser_address(client.issuer, bytes, client.untrusted)
  })
}

/// The scopes that the provider names in its settings, none when it does not say.
pub fn scopes_supported(
  client: Client(failure),
) -> Result(Option(List(String)), failure) {
  use <- apart(client)
  // `#oidcc_provider_configuration{}`, or `undefined` until it is loaded.
  let settings = provider_settings(atom.create(client.name))
  use <- bool.guard(
    settings == atom.to_dynamic(atom.create("undefined")),
    Error(client.unanswered("provider_not_ready")),
  )
  let named = decode.list(decode.string) |> decode.map(Some)
  decode.run(
    settings,
    decode.at([8], decode.one_of(named, [decode.success(None)])),
  )
  |> result.replace_error(client.untrusted("provider_settings"))
}

/// Exchanges the code of a finished sign-in. Only this client may be named as
/// the audience of the token.
pub fn exchange(
  client: Client(failure),
  code: String,
  nonce: String,
  verifier: String,
) -> Result(Confirmed, failure) {
  use <- apart(client)
  retrieve_token(
    code,
    atom.create(client.name),
    client.id,
    client.secret,
    oidc_options.named([
      #("redirect_uri", dynamic.string(client.redirect_uri)),
      #("nonce", dynamic.string(nonce)),
      #("pkce_verifier", dynamic.string(verifier)),
      #("trusted_audiences", dynamic.list([])),
      #("preferred_auth_methods", oidc_options.secret_methods()),
      #("request_opts", request_opts(client)),
    ]),
  )
  |> confirmed(client, _)
}

/// Asks the provider whether it still knows this person.
pub fn refresh(
  client: Client(failure),
  refresh_token: String,
  subject: String,
) -> Result(Confirmed, failure) {
  use <- apart(client)
  refresh_token_of(
    refresh_token,
    atom.create(client.name),
    client.id,
    client.secret,
    oidc_options.named([
      #("expected_subject", dynamic.string(subject)),
      #("trusted_audiences", dynamic.list([])),
      #("preferred_auth_methods", oidc_options.secret_methods()),
      #("request_opts", request_opts(client)),
    ]),
  )
  |> confirmed(client, _)
}

fn request_opts(client: Client(failure)) -> Dynamic {
  oidc_options.request_options(client.timeout_ms, client.issuer)
}

fn confirmed(
  client: Client(failure),
  returned: Result(Dynamic, Dynamic),
) -> Result(Confirmed, failure) {
  use token <- result.try(returned |> result.map_error(failure(client, _)))
  decode.run(token, token_decoder())
  |> result.replace_error(client.untrusted("no_id_token"))
}

/// `#oidcc_token{id, access, refresh, scope}`, where `id` is
/// `#oidcc_token_id{token, claims}` and `refresh` is `none` or
/// `#oidcc_token_refresh{token}`.
fn token_decoder() -> Decoder(Confirmed) {
  use claims <- decode.subfield(
    [1, 2],
    decode.dict(decode.string, decode.dynamic),
  )
  use subject <- decode.then(decode.at(
    [1, 2],
    decode.at(["sub"], decode.string),
  ))
  use refresh_token <- decode.field(
    3,
    decode.one_of(decode.at([1], decode.string) |> decode.map(Some), [
      decode.success(None),
    ]),
  )
  let texts = text_claims(claims)
  let verified_email = case dict.get(claims, "email_verified") {
    Ok(value) ->
      case decode.run(value, decode.bool) {
        Ok(True) -> dict.get(texts, "email") |> option.from_result
        Ok(False) | Error(_) -> None
      }
    Error(_) -> None
  }
  decode.success(Confirmed(
    subject:,
    claims: texts,
    verified_email:,
    refresh_token:,
  ))
}

/// Other claims may hold numbers, lists or objects; they are left out.
fn text_claims(claims: Dict(String, Dynamic)) -> Dict(String, String) {
  use texts, name, value <- dict.fold(claims, dict.new())
  case decode.run(value, decode.string) {
    Ok(text) -> dict.insert(texts, name, text)
    Error(_) -> texts
  }
}

/// `{http_error, Status, Body}`, `{Name, ...}`, `Name` or a reason of `httpc`.
fn failure(client: Client(failure), reason: Dynamic) -> failure {
  let name =
    decode.one_of(atom.decoder(), [decode.at([0], atom.decoder())])
    |> decode.run(reason, _)
    |> result.map(atom.to_string)
    |> result.unwrap("unknown")
  case name {
    "http_error" -> {
      let status = decode.run(reason, decode.at([1], decode.int))
      let code =
        decode.run(reason, decode.at([2], decode.at(["error"], decode.string)))
      case status, code {
        Ok(status), Ok(code) if status < 500 -> client.refused(code)
        _, _ -> client.unanswered("http_status")
      }
    }
    "missing_claim"
    | "sub_invalid"
    | "token_expired"
    | "token_not_yet_valid"
    | "none_alg_used"
    | "no_matching_key"
    | "no_matching_key_with_kid"
    | "invalid_jwt_token"
    | "signature_required"
    | "unsupported_signing_alg"
    | "bad_access_token_hash"
    | "invalid_property" -> client.untrusted(name)
    _ -> client.unanswered(name)
  }
}

/// Runs a call, at most two requests, in a process of its own: a late answer never
/// reaches the mailbox of the caller, and a crash is a failure without its values.
fn apart(
  client: Client(failure),
  work: fn() -> Result(value, failure),
) -> Result(value, failure) {
  let answers = process.new_subject()
  let worker =
    process.spawn_unlinked(fn() {
      let answer = case exception.rescue(work) {
        Ok(answer) -> answer
        Error(_) -> Error(client.unanswered("crashed"))
      }
      process.send(answers, answer)
    })
  case process.receive(answers, within: 2 * client.timeout_ms) {
    Ok(answer) -> answer
    Error(Nil) -> {
      process.kill(worker)
      Error(client.unanswered("timeout"))
    }
  }
}

@external(erlang, "application", "set_env")
fn set_env(application: Atom, name: Atom, value: Int) -> Atom

@external(erlang, "oidcc_provider_configuration_worker", "start_link")
fn start_worker(options: Dynamic) -> Result(Pid, Dynamic)

@external(erlang, "oidcc_provider_configuration_worker", "get_provider_configuration")
fn provider_settings(worker: Atom) -> Dynamic

@external(erlang, "erlang", "iolist_to_binary")
fn iolist_to_binary(parts: Dynamic) -> BitArray

@external(erlang, "oidcc", "create_redirect_url")
fn create_redirect_url(
  worker: Atom,
  client_id: String,
  client_secret: String,
  options: Dynamic,
) -> Result(Dynamic, Dynamic)

@external(erlang, "oidcc", "retrieve_token")
fn retrieve_token(
  code: String,
  worker: Atom,
  client_id: String,
  client_secret: String,
  options: Dynamic,
) -> Result(Dynamic, Dynamic)

@external(erlang, "oidcc", "refresh_token")
fn refresh_token_of(
  refresh_token: String,
  worker: Atom,
  client_id: String,
  client_secret: String,
  options: Dynamic,
) -> Result(Dynamic, Dynamic)

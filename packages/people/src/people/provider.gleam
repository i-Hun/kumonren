//// The adapter of a company provider: OpenID Connect through `oidcc`.

import ffi
import gleam/bit_array
import gleam/crypto
import gleam/dict.{type Dict}
import gleam/erlang/process
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import gleam/otp/supervision.{type ChildSpecification}
import gleam/result
import people/attempt.{type Attempt}
import people/domain
import people/ports
import people/vault

/// One request to the provider. A call makes at most two.
const request_ms = 10_000

/// Two computers never agree on the second.
const clock_skew_seconds = 10

/// The process that keeps the settings and keys of a provider.
pub type Worker {
  /// `supervised` starts it: the provider of the environment.
  Supervised
  /// Started by the first question. When it dies, the next one starts it again.
  OnDemand
}

/// It becomes an atom, so only an administrator makes new ones: one for each
/// issuer.
fn worker_name(worker: Worker, issuer: String) -> String {
  case worker {
    Supervised -> "kumonren_people_provider"
    OnDemand ->
      "kumonren_people_provider_"
      <> {
        crypto.hash(crypto.Sha256, <<issuer:utf8>>)
        |> bit_array.base16_encode
      }
  }
}

/// Starts without the provider and loads its settings in the background.
pub fn supervised(issuer: String) -> ChildSpecification(Nil) {
  use <- supervision.worker
  start(Supervised, issuer)
  |> result.map(fn(pid) { actor.Started(pid:, data: Nil) })
  |> result.map_error(fn(failure) {
    actor.InitFailed(ffi.oidc_start_failure_to_string(failure))
  })
}

fn start(
  worker: Worker,
  issuer: String,
) -> Result(process.Pid, ffi.OidcStartFailure) {
  let name = worker_name(worker, issuer)
  ffi.oidc_start(name, issuer, request_ms, clock_skew_seconds)
}

/// The process lives with the one that started it, which has to outlast the
/// request. A second start of the same name does nothing.
fn started(worker: Worker, issuer: String) -> Nil {
  case worker {
    Supervised -> Nil
    OnDemand -> {
      let done = process.new_subject()
      process.spawn_unlinked(fn() {
        let started = start(worker, issuer)
        process.send(done, Nil)
        case started {
          Ok(_) -> process.sleep_forever()
          Error(_) -> Nil
        }
      })
      // Without an answer the question that follows fails by itself.
      let _ = process.receive(done, within: request_ms)
      Nil
    }
  }
}

/// Asks with the settings that the process of `worker` keeps. Until they are
/// there every call is `Unanswered`. `redirect_uri` is where the provider sends
/// the browser back. `scopes` are in addition to `openid` and `profile`,
/// `params` go with every request of a browser, `grant_secret` seals the
/// background grants. Only a token with `required_claim` counts.
pub fn provider(
  worker worker: Worker,
  issuer issuer: String,
  client_id client_id: String,
  client_secret client_secret: String,
  redirect_uri redirect_uri: String,
  scopes scopes: List(String),
  params params: List(#(String, String)),
  required_claim required_claim: Option(#(String, String)),
  grant_secret grant_secret: String,
  seen seen: fn(fn(String) -> Option(String), String) -> Result(Nil, error),
) -> ports.Provider {
  let client = fn() {
    started(worker, issuer)
    ffi.oidc_client(
      worker_name(worker, issuer),
      client_id,
      client_secret,
      redirect_uri,
      issuer,
      request_ms,
      refused,
      ports.Untrusted,
      ports.Unanswered,
    )
  }
  let scopes = list.unique(["openid", "profile", ..scopes])
  let url = fn(attempt, scopes, others) {
    ffi.oidc_sign_in_url(
      client(),
      scopes,
      attempt.state(attempt),
      attempt.nonce(attempt),
      attempt.verifier(attempt),
      others,
    )
  }
  let said = fn(claims, subject, verified_email, refresh_token) {
    use Nil <- result.try(admitted(claims, required_claim))
    // Before the person is written: what is learnt here may shut them out.
    let recorded =
      seen(directory_key(claims, _, subject:, verified_email:), subject)
    use Nil <- result.map(
      recorded |> result.replace_error(ports.Unrecorded(refresh_token:)),
    )
    ports.Confirmed(
      subject:,
      name: name(claims),
      verified_email:,
      refresh_token:,
    )
  }
  ports.Provider(
    issuer:,
    fresh_seconds: domain.fresh_limit,
    vault: vault.vault(grant_secret),
    sign_in_url: fn(attempt) { url(attempt, scopes, params) },
    grant_url: fn(attempt, silent) {
      use supported <- result.try(ffi.oidc_scopes_supported(client()))
      url(
        attempt,
        grant_scopes(scopes, supported),
        grant_options(params, silent),
      )
    },
    exchange: fn(code, attempt) {
      ffi.oidc_exchange(
        client(),
        code,
        attempt.nonce(attempt),
        attempt.verifier(attempt),
      )
      |> result.try(fn(token) {
        said(
          token.claims,
          token.subject,
          token.verified_email,
          token.refresh_token,
        )
      })
    },
    refresh: fn(refresh_token, subject) {
      ffi.oidc_refresh(client(), refresh_token, subject)
      |> result.try(fn(token) {
        said(
          token.claims,
          token.subject,
          token.verified_email,
          token.refresh_token,
        )
      })
    },
    elsewhere: alone,
  )
}

/// What a company directory knows this person by: the value of `claim`, which
/// for `sub` is the subject itself. An address counts only when the provider says
/// that it is theirs: some let a person write any.
pub fn directory_key(
  claims: Dict(String, String),
  claim: String,
  subject subject: String,
  verified_email verified_email: Option(String),
) -> Option(String) {
  case claim {
    "sub" -> Some(subject)
    "email" -> verified_email
    _ -> dict.get(claims, claim) |> option.from_result
  }
}

/// A token without the claim that the installation asks for is one of somebody
/// else. This counts as a no of the provider, so it also ends a session.
pub fn admitted(
  claims: Dict(String, String),
  required: Option(#(String, String)),
) -> Result(Nil, ports.ProviderError) {
  case required {
    None -> Ok(Nil)
    Some(#(claim, value)) ->
      case dict.get(claims, claim) == Ok(value) {
        True -> Ok(Nil)
        False -> Error(ports.Denied("required claim " <> claim))
      }
  }
}

/// A provider that wants the consent of the person for `offline_access` refuses a
/// silent request, so only one that nobody chose is silent. A silent request
/// has no other `prompt`.
pub fn grant_options(
  params: List(#(String, String)),
  silent: Bool,
) -> List(#(String, String)) {
  case silent {
    True -> list.key_set(params, "prompt", "none")
    False -> params
  }
}

/// A provider that does not know `offline_access` would refuse the whole request.
/// One where it is configured already gets it either way.
pub fn grant_scopes(
  scopes: List(String),
  supported: Option(List(String)),
) -> List(String) {
  case option.unwrap(supported, []) |> list.contains("offline_access") {
    True -> list.unique(list.append(scopes, ["offline_access"]))
    False -> scopes
  }
}

/// A provider that somebody else speaks to. `failed` and `said` convert the types
/// of the caller.
pub fn custom(
  issuer issuer: String,
  fresh_seconds fresh_seconds: Int,
  grant_secret grant_secret: String,
  sign_in_url sign_in_url: fn(Attempt) -> Result(String, refusal),
  grant_url grant_url: fn(Attempt, Bool) -> Result(String, refusal),
  exchange exchange: fn(String, Attempt) -> Result(confirmed, refusal),
  refresh refresh: fn(String, String) -> Result(confirmed, refusal),
  said said: fn(confirmed) -> ports.Confirmed,
  failed failed: fn(refusal) -> ports.ProviderError,
) -> ports.Provider {
  let answer = fn(answer) {
    answer |> result.map(said) |> result.map_error(failed)
  }
  ports.Provider(
    issuer:,
    fresh_seconds:,
    vault: vault.vault(grant_secret),
    sign_in_url: fn(attempt) {
      sign_in_url(attempt) |> result.map_error(failed)
    },
    grant_url: fn(attempt, silent) {
      grant_url(attempt, silent) |> result.map_error(failed)
    },
    exchange: fn(code, attempt) { exchange(code, attempt) |> answer },
    refresh: fn(token, subject) { refresh(token, subject) |> answer },
    elsewhere: alone,
  )
}

fn alone(_issuer: String) -> Result(Option(ports.Provider), ports.StoreError) {
  Ok(None)
}

/// The error that the browser brought back instead of a code. Anybody can write
/// one into an address, so only known words get further.
pub fn returned(error: String) -> ports.ProviderError {
  case refused(error) {
    ports.Denied(_) as denied -> denied
    ports.Untrusted(_) | ports.Unanswered(_) | ports.Unrecorded(_) ->
      case error {
        "invalid_request"
        | "unauthorized_client"
        | "unsupported_response_type"
        | "invalid_scope"
        | "server_error"
        | "temporarily_unavailable" -> ports.Unanswered(error)
        _ -> ports.Unanswered("unknown_error")
      }
  }
}

/// RFC 6749 and OpenID Connect: these mean the person or the grant. Any other
/// code is about our client or the state of the provider, and says nothing about
/// the person.
fn refused(code: String) -> ports.ProviderError {
  case code {
    "invalid_grant"
    | "access_denied"
    | "interaction_required"
    | "login_required"
    | "consent_required" -> ports.Denied(code)
    _ -> ports.Unanswered(code)
  }
}

/// Empty when the provider tells none.
fn name(claims: Dict(String, String)) -> String {
  ["name", "preferred_username"]
  |> list.find_map(dict.get(claims, _))
  |> result.unwrap("")
}

//// The adapter of a company provider: OpenID Connect through `oidcc`.

import ffi
import gleam/dict
import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode
import gleam/list
import gleam/option.{type Option}
import gleam/otp/actor
import gleam/otp/supervision.{type ChildSpecification}
import gleam/result
import people/attempt.{type Attempt}
import people/domain
import people/ports
import people/vault

pub type Settings {
  Settings(
    issuer: String,
    client_id: String,
    client_secret: String,
    /// Where the provider sends the browser back.
    redirect_uri: String,
    /// In addition to `openid` and `profile`.
    scopes: List(String),
    /// Seals the background grants.
    grant_secret: String,
  )
}

/// One request to the provider. A call makes at most two.
const request_ms = 10_000

/// Two computers never agree on the second.
const clock_skew_seconds = 10

/// The process that keeps the settings and keys of the provider. It becomes an
/// atom, so the name is fixed: one provider for an installation.
const worker = "kumoren_people_provider"

pub fn supervised(settings: Settings) -> ChildSpecification(Nil) {
  use <- supervision.worker
  case ffi.oidc_start(worker, settings.issuer, request_ms, clock_skew_seconds) {
    Ok(pid) -> Ok(actor.Started(pid:, data: Nil))
    Error(reason) -> Error(actor.InitFailed(reason))
  }
}

pub fn provider(settings: Settings) -> ports.Provider {
  let Settings(
    issuer:,
    client_id:,
    client_secret:,
    redirect_uri:,
    scopes:,
    grant_secret:,
  ) = settings
  let client =
    ffi.oidc_client(
      worker,
      client_id,
      client_secret,
      redirect_uri,
      request_ms,
      refused,
      ports.Untrusted,
      ports.Unanswered,
    )
  let scopes = list.unique(["openid", "profile", ..scopes])
  let url = fn(attempt, scopes, others) {
    ffi.oidc_sign_in_url(
      client,
      scopes,
      attempt.state(attempt),
      attempt.nonce(attempt),
      attempt.verifier(attempt),
      others,
    )
  }
  ports.Provider(
    issuer:,
    fresh_seconds: domain.fresh_limit,
    vault: vault.vault(grant_secret),
    sign_in_url: fn(attempt) { url(attempt, scopes, []) },
    grant_url: fn(attempt) {
      use supported <- result.try(ffi.oidc_scopes_supported(client))
      url(attempt, grant_scopes(scopes, supported), [#("prompt", "none")])
    },
    exchange: fn(code, attempt) {
      ffi.oidc_exchange(
        client,
        code,
        attempt.nonce(attempt),
        attempt.verifier(attempt),
      )
      |> result.map(fn(confirmed) {
        ports.Confirmed(
          subject: confirmed.subject,
          name: name(confirmed.claims),
          refresh_token: confirmed.refresh_token,
        )
      })
    },
    refresh: fn(refresh_token, subject) {
      ffi.oidc_refresh(client, refresh_token, subject)
      |> result.map(fn(confirmed) {
        ports.Confirmed(
          subject: confirmed.subject,
          name: name(confirmed.claims),
          refresh_token: confirmed.refresh_token,
        )
      })
    },
  )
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
  grant_url grant_url: fn(Attempt) -> Result(String, refusal),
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
    grant_url: fn(attempt) { grant_url(attempt) |> result.map_error(failed) },
    exchange: fn(code, attempt) { exchange(code, attempt) |> answer },
    refresh: fn(token, subject) { refresh(token, subject) |> answer },
  )
}

/// The error that the browser brought back instead of a code. Anybody can write
/// one into an address, so only known words get further.
pub fn returned(error: String) -> ports.ProviderError {
  case refused(error) {
    ports.Denied(_) as denied -> denied
    ports.Untrusted(_) | ports.Unanswered(_) ->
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
fn name(claims: Dynamic) -> String {
  let claims =
    decode.run(claims, decode.dict(decode.string, decode.dynamic))
    |> result.unwrap(dict.new())
  ["name", "preferred_username"]
  |> list.find_map(fn(claim) {
    use value <- result.try(dict.get(claims, claim))
    decode.run(value, decode.string) |> result.replace_error(Nil)
  })
  |> result.unwrap("")
}

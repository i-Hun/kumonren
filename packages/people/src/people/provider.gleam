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

/// One request to the provider. A call makes at most two.
const request_ms = 10_000

/// Two computers never agree on the second.
const clock_skew_seconds = 10

/// The process that keeps the settings and keys of the provider. It becomes an
/// atom, so the name is fixed: one provider for an installation.
const worker = "kumoren_people_provider"

pub fn supervised(issuer: String) -> ChildSpecification(Nil) {
  use <- supervision.worker
  case ffi.oidc_start(worker, issuer, request_ms, clock_skew_seconds) {
    Ok(pid) -> Ok(actor.Started(pid:, data: Nil))
    Error(reason) -> Error(actor.InitFailed(reason))
  }
}

/// `redirect_uri` is where the provider sends the browser back. `scopes` are in
/// addition to `openid` and `profile`, `grant_secret` seals the background grants.
pub fn provider(
  issuer issuer: String,
  client_id client_id: String,
  client_secret client_secret: String,
  redirect_uri redirect_uri: String,
  scopes scopes: List(String),
  grant_secret grant_secret: String,
) -> ports.Provider {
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
    grant_url: fn(attempt, silent) {
      use supported <- result.try(ffi.oidc_scopes_supported(client))
      url(attempt, grant_scopes(scopes, supported), grant_options(silent))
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

/// A provider that wants the consent of the person for `offline_access` refuses a
/// silent request, so only one that nobody chose is silent.
pub fn grant_options(silent: Bool) -> List(#(String, String)) {
  case silent {
    True -> [#("prompt", "none")]
    False -> []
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

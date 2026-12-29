//// What a server, its provider and a registration say (RFC 9728, 8414, 7591),
//// and the parameters of a challenge. Pure.

import gleam/dynamic/decode.{type Decoder}
import gleam/option.{type Option, None}
import gleam/result
import gleam/string

pub type Resource {
  Resource(resource: String, providers: List(String), scopes: List(String))
}

pub type Provider {
  Provider(
    issuer: String,
    authorization_endpoint: String,
    token_endpoint: String,
    registration_endpoint: Option(String),
    challenges: List(String),
    scopes: List(String),
    names_itself: Bool,
  )
}

/// `name="value", name=value` of RFC 9110, with the names in lower case.
pub fn parameters(text: String) -> List(#(String, String)) {
  following(text, [])
}

fn following(
  text: String,
  found: List(#(String, String)),
) -> List(#(String, String)) {
  let text = string.trim_start(text)
  let text = case string.starts_with(text, ",") {
    True -> string.trim_start(string.drop_start(text, 1))
    False -> text
  }
  case string.split_once(text, "=") {
    Error(Nil) -> found
    Ok(#(name, rest)) -> {
      let #(value, rest) = case rest {
        "\"" <> quoted ->
          string.split_once(quoted, "\"") |> result.unwrap(#(quoted, ""))
        _ -> string.split_once(rest, ",") |> result.unwrap(#(rest, ""))
      }
      following(rest, [
        #(string.lowercase(string.trim(name)), string.trim(value)),
        ..found
      ])
    }
  }
}

pub fn resource() -> Decoder(Resource) {
  use resource <- decode.field("resource", decode.string)
  use providers <- texts("authorization_servers")
  use scopes <- texts("scopes_supported")
  decode.success(Resource(resource:, providers:, scopes:))
}

pub fn provider() -> Decoder(Provider) {
  use issuer <- decode.field("issuer", decode.string)
  use authorization_endpoint <- decode.field(
    "authorization_endpoint",
    decode.string,
  )
  use token_endpoint <- decode.field("token_endpoint", decode.string)
  use registration_endpoint <- maybe("registration_endpoint", decode.string)
  use challenges <- texts("code_challenge_methods_supported")
  use scopes <- texts("scopes_supported")
  use names_itself <- maybe(
    "authorization_response_iss_parameter_supported",
    decode.bool,
  )
  decode.success(Provider(
    issuer:,
    authorization_endpoint:,
    token_endpoint:,
    registration_endpoint:,
    challenges:,
    scopes:,
    names_itself: option.unwrap(names_itself, False),
  ))
}

pub fn client() -> Decoder(#(String, Option(String), Option(String))) {
  use client_id <- decode.field("client_id", decode.string)
  use method <- maybe("token_endpoint_auth_method", decode.string)
  use secret <- maybe("client_secret", decode.string)
  decode.success(#(client_id, method, secret))
}

fn maybe(
  name: String,
  decoder: Decoder(value),
  next: fn(Option(value)) -> Decoder(whole),
) -> Decoder(whole) {
  decode.optional_field(name, None, decode.optional(decoder), next)
}

fn texts(
  name: String,
  next: fn(List(String)) -> Decoder(whole),
) -> Decoder(whole) {
  use found <- maybe(name, decode.list(decode.string))
  next(option.unwrap(found, []))
}

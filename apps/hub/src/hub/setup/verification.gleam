//// A terminal sign-in receipt, bound to both the new session and this CLI run.
//// The existing authorization-code callback is the only issuer of receipts.

import gleam/bit_array
import gleam/crypto
import gleam/http/request
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/attempt_cookie
import hub/context.{type Context}
import hub/cookies
import people
import wisp.{type Request}

pub type Fault {
  InvalidProof
}

pub fn challenge(request: Request) -> Result(Option(String), Fault) {
  case list.key_find(wisp.get_query(request), "setup_verify") {
    Error(Nil) -> Ok(None)
    Ok(value) -> {
      use _ <- result.map(nonce(value))
      Some(value)
    }
  }
}

pub fn code(request: Request, secret: String, challenge: String) -> String {
  let text =
    attempt_cookie.stamp(payload(secret, challenge), people.attempt_seconds)
  cookies.value(secret)
  <> "."
  <> wisp.sign_message(request, <<text:utf8>>, crypto.Sha256)
}

/// The ordinary GET remains a historical read with no claim of verification.
pub fn checked(request: Request, context: Context) -> Result(Bool, Fault) {
  case request.get_header(request, "x-kumonren-setup-verification") {
    Error(Nil) -> Ok(False)
    Ok(header) -> {
      use #(challenge, proof) <- result.try(
        string.split_once(header, ".") |> result.replace_error(InvalidProof),
      )
      use Nil <- result.try(nonce(challenge))
      use cookies.Session(secret:, ..) <- result.try(
        cookies.session(request, context) |> option.to_result(InvalidProof),
      )
      use text <- result.try(
        wisp.verify_signed_message(request, proof)
        |> result.replace_error(InvalidProof),
      )
      use text <- result.try(
        bit_array.to_string(text) |> result.replace_error(InvalidProof),
      )
      case attempt_cookie.unstamp(text) == Some(payload(secret, challenge)) {
        True -> Ok(True)
        False -> Error(InvalidProof)
      }
    }
  }
}

fn nonce(text: String) -> Result(Nil, Fault) {
  use bytes <- result.try(
    bit_array.base16_decode(text) |> result.replace_error(InvalidProof),
  )
  case bit_array.byte_size(bytes) == 16 {
    True -> Ok(Nil)
    False -> Error(InvalidProof)
  }
}

fn payload(secret: String, challenge: String) -> String {
  let bound =
    crypto.hash(crypto.Sha256, <<secret:utf8>>) |> bit_array.base16_encode
  "team-setup-verification:" <> challenge <> ":" <> bound
}

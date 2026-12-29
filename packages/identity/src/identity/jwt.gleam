//// A signed text in the form of a JWT, shared by the issue and verify slices.
////
//// The only algorithm is Ed25519. `open` never reads the header: it must be
//// the exact text that one of the keys writes, so a token cannot choose how it
//// is checked.

import ffi
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/json.{type Json}
import gleam/list
import gleam/result
import gleam/string

/// A key pair with the header that its tokens carry. Only `key` can build one.
pub opaque type Key {
  Key(private: BitArray, public: BitArray, id: String, header: String)
}

/// Why a secret gives no pair.
pub type KeyError {
  /// The curve gave no public half for the secret.
  NoPublicKey
}

/// The key could not sign.
pub type SignError {
  NotSigned
}

/// Why a token is not one that our keys signed.
pub type OpenError {
  NotThreeParts
  /// The header is not the one that any of the keys writes.
  UnknownHeader(header: String)
  SignatureNotDecoded(signature: String)
  WrongSignature
  /// Signed, but the claims are not text in base64.
  ClaimsNotDecoded(claims: String)
}

/// The version keeps this use of the secret apart from any other.
const context = "kumonren.turn.v2"

/// The secret itself never signs. The same secret always gives the same pair,
/// so an installation keeps one secret and no key file.
pub fn key(secret: String) -> Result(Key, KeyError) {
  let private = crypto.hmac(<<context:utf8>>, crypto.Sha256, <<secret:utf8>>)
  use public <- result.map(
    ffi.ed25519_public_key(private) |> result.replace_error(NoPublicKey),
  )
  let id = thumbprint(public)
  let header =
    json.object([
      #("alg", json.string("EdDSA")),
      #("typ", json.string("JWT")),
      #("kid", json.string(id)),
    ])
    |> json.to_string
    |> encode_text
  Key(private:, public:, id:, header:)
}

/// `claims` go into the token as they are and can be read by anybody who has
/// it.
pub fn sign(key: Key, claims: String) -> Result(String, SignError) {
  let signed = key.header <> "." <> encode_text(claims)
  use signature <- result.map(
    ffi.ed25519_sign(<<signed:utf8>>, key.private)
    |> result.replace_error(NotSigned),
  )
  signed <> "." <> encode(signature)
}

/// The claims of a token that one of the keys signed.
pub fn open(token: String, keys: List(Key)) -> Result(String, OpenError) {
  case string.split(token, on: ".") {
    [header, claims, signature] -> {
      use key <- result.try(
        list.find(keys, fn(key) { key.header == header })
        |> result.replace_error(UnknownHeader(header)),
      )
      use signature <- result.try(
        bit_array.base64_url_decode(signature)
        |> result.replace_error(SignatureNotDecoded(signature)),
      )
      let signed = <<header:utf8, ".":utf8, claims:utf8>>
      use <- bool.guard(
        !ffi.ed25519_verify(signed, signature, key.public),
        Error(WrongSignature),
      )
      bit_array.base64_url_decode(claims)
      |> result.try(bit_array.to_string)
      |> result.replace_error(ClaimsNotDecoded(claims))
    }
    _ -> Error(NotThreeParts)
  }
}

/// The public half as a JSON Web Key (RFC 8037).
pub fn public(key: Key) -> Json {
  json.object([
    #("kty", json.string("OKP")),
    #("crv", json.string("Ed25519")),
    #("x", json.string(encode(key.public))),
    #("kid", json.string(key.id)),
    #("alg", json.string("EdDSA")),
    #("use", json.string("sig")),
  ])
}

/// RFC 7638: the hash of the required fields in the order of their names.
fn thumbprint(public: BitArray) -> String {
  let text =
    "{\"crv\":\"Ed25519\",\"kty\":\"OKP\",\"x\":\"" <> encode(public) <> "\"}"
  crypto.hash(crypto.Sha256, <<text:utf8>>) |> encode
}

fn encode_text(text: String) -> String {
  encode(<<text:utf8>>)
}

fn encode(bytes: BitArray) -> String {
  bit_array.base64_url_encode(bytes, False)
}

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

pub opaque type Key {
  Key(private: BitArray, public: BitArray, id: String, header: String)
}

/// The version keeps this use of the secret apart from any other.
const context = "kumoren.turn.v2"

/// The secret itself never signs. The same secret always gives the same pair,
/// so an installation keeps one secret and no key file.
pub fn key(secret: String) -> Result(Key, Nil) {
  let private = crypto.hmac(<<context:utf8>>, crypto.Sha256, <<secret:utf8>>)
  use public <- result.map(
    ffi.ed25519_public_key(private) |> result.replace_error(Nil),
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

pub fn sign(key: Key, claims: String) -> Result(String, Nil) {
  let signed = key.header <> "." <> encode_text(claims)
  use signature <- result.map(
    ffi.ed25519_sign(<<signed:utf8>>, key.private) |> result.replace_error(Nil),
  )
  signed <> "." <> encode(signature)
}

/// The claims of a token that one of the keys signed.
pub fn open(token: String, keys: List(Key)) -> Result(String, Nil) {
  case string.split(token, on: ".") {
    [header, claims, signature] -> {
      use key <- result.try(list.find(keys, fn(key) { key.header == header }))
      use signature <- result.try(bit_array.base64_url_decode(signature))
      let signed = <<header:utf8, ".":utf8, claims:utf8>>
      use <- bool.guard(
        !ffi.ed25519_verify(signed, signature, key.public),
        Error(Nil),
      )
      bit_array.base64_url_decode(claims) |> result.try(bit_array.to_string)
    }
    _ -> Error(Nil)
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

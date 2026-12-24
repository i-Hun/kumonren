//// The random secret of a cookie and what comes from it. The server keeps none of
//// it: the database has only the digest.

import ffi
import gleam/bit_array
import gleam/crypto
import gleam/result
import gleam/string

const secret_bytes = 32

/// It never appears in an error or a log.
pub opaque type Secret {
  Secret(bytes: BitArray)
}

pub fn new() -> Secret {
  Secret(crypto.strong_random_bytes(secret_bytes))
}

pub fn to_text(secret: Secret) -> String {
  encode(secret.bytes)
}

pub fn from_text(text: String) -> Result(Secret, Nil) {
  case bit_array.base64_url_decode(text) {
    Ok(<<_:bytes-size(secret_bytes)>> as bytes) -> Ok(Secret(bytes))
    _ -> Error(Nil)
  }
}

/// Finds the row of the secret and gives nothing back.
pub fn digest(secret: Secret) -> String {
  crypto.hash(crypto.Sha256, secret.bytes)
  |> bit_array.base16_encode
  |> string.lowercase
}

/// A random id that is no secret, in the form of the ids of people.
pub fn new_id() -> String {
  crypto.strong_random_bytes(16)
  |> bit_array.base16_encode
  |> string.lowercase
}

/// A value for one use. It tells nothing about the secret or about the value for
/// another use.
pub fn value_for(secret: Secret, use_for: String) -> String {
  encode(key(secret, use_for))
}

/// The key of the forms of a browser with this cookie.
pub fn form_key(cookie: String) -> String {
  case from_text(cookie) {
    Ok(secret) -> value_for(secret, "form")
    // Fits no form.
    Error(Nil) -> value_for(new(), "form")
  }
}

/// Whoever has the table but not the cookie cannot read a sealed text.
pub fn seal(secret: Secret, text: String) -> Result(BitArray, Nil) {
  ffi.aes_seal(<<text:utf8>>, key(secret, "seal"), <<digest(secret):utf8>>)
}

pub fn unseal(secret: Secret, sealed: BitArray) -> Result(String, Nil) {
  ffi.aes_open(sealed, key(secret, "seal"), <<digest(secret):utf8>>)
  |> result.try(bit_array.to_string)
}

pub fn same(a: String, b: String) -> Bool {
  crypto.secure_compare(<<a:utf8>>, <<b:utf8>>)
}

fn key(secret: Secret, use_for: String) -> BitArray {
  crypto.hmac(
    <<"kumoren.people.":utf8, use_for:utf8>>,
    crypto.Sha256,
    secret.bytes,
  )
}

fn encode(bytes: BitArray) -> String {
  bit_array.base64_url_encode(bytes, False)
}

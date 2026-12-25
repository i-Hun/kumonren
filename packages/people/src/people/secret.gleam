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

/// The text of a cookie that no `to_text` wrote.
pub type NotASecret {
  NotASecret
}

/// The encryption failed. The text is not in the error.
pub type SealError {
  NotSealed
}

/// Why a sealed text cannot be read.
pub type UnsealError {
  /// Sealed with another secret, or changed since.
  NotOpened
  NotText
}

/// 32 random bytes of the operating system.
pub fn new() -> Secret {
  Secret(crypto.strong_random_bytes(secret_bytes))
}

/// For the cookie only. The text is the secret itself.
pub fn to_text(secret: Secret) -> String {
  encode(secret.bytes)
}

/// Any 32 bytes in this encoding pass; only the database knows whether they are
/// a session.
pub fn from_text(text: String) -> Result(Secret, NotASecret) {
  case bit_array.base64_url_decode(text) {
    Ok(<<_:bytes-size(secret_bytes)>> as bytes) -> Ok(Secret(bytes))
    _ -> Error(NotASecret)
  }
}

/// Finds the row of the secret and gives nothing back.
pub fn digest(secret: Secret) -> String {
  crypto.hash(crypto.Sha256, secret.bytes)
  |> bit_array.base16_encode
  |> string.lowercase
}

/// A value for one use. It tells nothing about the secret or about the value for
/// another use.
pub fn value_for(secret: Secret, use_for: String) -> String {
  encode(key(secret, use_for))
}

/// Whoever has the table but not the cookie cannot read a sealed text.
pub fn seal(secret: Secret, text: String) -> Result(BitArray, SealError) {
  ffi.aes_seal(<<text:utf8>>, key(secret, "seal"), <<digest(secret):utf8>>)
  |> result.replace_error(NotSealed)
}

/// The text that `seal` got with the same secret.
pub fn unseal(secret: Secret, sealed: BitArray) -> Result(String, UnsealError) {
  ffi.aes_open(sealed, key(secret, "seal"), <<digest(secret):utf8>>)
  |> result.replace_error(NotOpened)
  |> result.try(fn(bytes) {
    bit_array.to_string(bytes) |> result.replace_error(NotText)
  })
}

/// Takes equally long wherever the texts differ, so the time tells nothing
/// about a secret.
pub fn same(a: String, b: String) -> Bool {
  crypto.secure_compare(<<a:utf8>>, <<b:utf8>>)
}

fn key(secret: Secret, use_for: String) -> BitArray {
  crypto.hmac(
    <<"kumonren.people.":utf8, use_for:utf8>>,
    crypto.Sha256,
    secret.bytes,
  )
}

fn encode(bytes: BitArray) -> String {
  bit_array.base64_url_encode(bytes, False)
}

/// The key that a form of the session with this cookie carries.
pub fn form_key(cookie: String) -> String {
  case from_text(cookie) {
    Ok(secret) -> value_for(secret, "form")
    // Fits no form.
    Error(NotASecret) -> value_for(new(), "form")
  }
}

/// A new id of a person.
pub fn new_id() -> String {
  crypto.strong_random_bytes(16)
  |> bit_array.base16_encode
  |> string.lowercase
}

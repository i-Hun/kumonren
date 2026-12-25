//// How a background grant is kept: encrypted with a secret that only the hub has,
//// and bound to its person.

import ffi
import gleam/bit_array
import gleam/crypto
import gleam/result
import people/secret

/// Opens the grants. It never appears in an error or a log.
pub opaque type Vault {
  /// A function, so that nothing prints the key by accident.
  Vault(key: fn() -> BitArray)
}

pub fn vault(secret: String) -> Vault {
  let key =
    crypto.hmac(<<"kumonren.people.background":utf8>>, crypto.Sha256, <<
      secret:utf8,
    >>)
  Vault(fn() { key })
}

pub fn seal(
  vault: Vault,
  person_id: String,
  token: String,
) -> Result(BitArray, secret.SealError) {
  ffi.aes_seal(<<token:utf8>>, vault.key(), <<person_id:utf8>>)
  |> result.replace_error(secret.NotSealed)
}

/// Fails for another secret and for the row of another person.
pub fn open(
  vault: Vault,
  person_id: String,
  sealed: BitArray,
) -> Result(String, secret.UnsealError) {
  ffi.aes_open(sealed, vault.key(), <<person_id:utf8>>)
  |> result.replace_error(secret.NotOpened)
  |> result.try(fn(bytes) {
    bit_array.to_string(bytes) |> result.replace_error(secret.NotText)
  })
}

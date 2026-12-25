//// The part of the bridge that encrypts with AES-256-GCM through `crypto` of
//// Erlang.

import gleam/bool
import gleam/crypto
import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode
import gleam/erlang/atom.{type Atom}
import gleam/result

const key_bytes = 32

const nonce_bytes = 12

const tag_bytes = 16

/// Why bytes were not sealed or not opened.
pub type Failure {
  /// A key is 32 bytes.
  WrongKeySize(bytes: Int)
  /// Too few bytes to hold the nonce and the tag.
  TooShort(bytes: Int)
  /// Another key or another `about`, or somebody changed the bytes.
  NotAuthentic
}

/// The random nonce, the tag and the encrypted bytes in one piece. `about` is
/// bound to them but not kept: `open` must get the same.
pub fn seal(
  bytes: BitArray,
  key: BitArray,
  about: BitArray,
) -> Result(BitArray, Failure) {
  let key_size = size(key)
  use <- bool.guard(key_size != key_bytes, Error(WrongKeySize(key_size)))
  let nonce = crypto.strong_random_bytes(nonce_bytes)
  let #(encrypted, tag) =
    encrypt(cipher(), key, nonce, bytes, about, tag_bytes, True)
  Ok(<<nonce:bits, tag:bits, encrypted:bits>>)
}

/// The bytes that `seal` got. They are returned only when key, `about` and
/// every sealed byte are the same.
pub fn open(
  sealed: BitArray,
  key: BitArray,
  about: BitArray,
) -> Result(BitArray, Failure) {
  let key_size = size(key)
  use <- bool.guard(key_size != key_bytes, Error(WrongKeySize(key_size)))
  case sealed {
    <<nonce:bytes-size(nonce_bytes), tag:bytes-size(tag_bytes), encrypted:bits>> ->
      // The atom `error` when the tag does not fit.
      decrypt(cipher(), key, nonce, encrypted, about, tag, False)
      |> decode.run(decode.bit_array)
      |> result.replace_error(NotAuthentic)
    _ -> Error(TooShort(bytes: size(sealed)))
  }
}

fn cipher() -> Atom {
  atom.create("aes_256_gcm")
}

@external(erlang, "erlang", "byte_size")
fn size(bytes: BitArray) -> Int

@external(erlang, "crypto", "crypto_one_time_aead")
fn encrypt(
  cipher: Atom,
  key: BitArray,
  nonce: BitArray,
  bytes: BitArray,
  about: BitArray,
  tag_bytes: Int,
  encrypt: Bool,
) -> #(BitArray, BitArray)

@external(erlang, "crypto", "crypto_one_time_aead")
fn decrypt(
  cipher: Atom,
  key: BitArray,
  nonce: BitArray,
  encrypted: BitArray,
  about: BitArray,
  tag: BitArray,
  encrypt: Bool,
) -> Dynamic

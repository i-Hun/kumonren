//// The part of the bridge that signs with Ed25519 through `crypto` of Erlang.

import gleam/bool
import gleam/dynamic.{type Dynamic}
import gleam/erlang/atom.{type Atom}

const seed_bytes = 32

/// Why there is no public key or signature.
pub type Failure {
  /// A private key is 32 bytes.
  WrongKeySize(bytes: Int)
}

/// The public key of a private one. The private key is any 32 bytes.
pub fn public_key(private_key: BitArray) -> Result(BitArray, Failure) {
  let bytes = size(private_key)
  use <- bool.guard(bytes != seed_bytes, Error(WrongKeySize(bytes:)))
  let #(public_key, _) =
    generate_key(atom.create("eddsa"), atom.create("ed25519"), private_key)
  Ok(public_key)
}

/// The signature, 64 bytes. The private key is the 32 bytes that `public_key`
/// takes.
pub fn sign(
  message: BitArray,
  private_key: BitArray,
) -> Result(BitArray, Failure) {
  let bytes = size(private_key)
  use <- bool.guard(bytes != seed_bytes, Error(WrongKeySize(bytes:)))
  Ok(sign_message(
    atom.create("eddsa"),
    atom.create("none"),
    message,
    parameters(private_key),
  ))
}

/// A public key that is not 32 bytes long verifies nothing.
pub fn verify(
  message: BitArray,
  signature: BitArray,
  public_key: BitArray,
) -> Bool {
  size(public_key) == seed_bytes
  && verify_message(
    atom.create("eddsa"),
    atom.create("none"),
    message,
    signature,
    parameters(public_key),
  )
}

fn parameters(key: BitArray) -> List(Dynamic) {
  [dynamic.bit_array(key), atom.to_dynamic(atom.create("ed25519"))]
}

@external(erlang, "erlang", "byte_size")
fn size(bytes: BitArray) -> Int

@external(erlang, "crypto", "generate_key")
fn generate_key(
  kind: Atom,
  curve: Atom,
  private_key: BitArray,
) -> #(BitArray, BitArray)

@external(erlang, "crypto", "sign")
fn sign_message(
  algorithm: Atom,
  digest: Atom,
  message: BitArray,
  key: List(Dynamic),
) -> BitArray

@external(erlang, "crypto", "verify")
fn verify_message(
  algorithm: Atom,
  digest: Atom,
  message: BitArray,
  signature: BitArray,
  key: List(Dynamic),
) -> Bool

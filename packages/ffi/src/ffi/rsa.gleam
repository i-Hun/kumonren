//// The part of the bridge that checks RSA signatures through `crypto` of
//// Erlang.

import gleam/erlang/atom.{type Atom}

/// Whether the signature of the message is that of the key, with SHA-256 and
/// the padding of PKCS #1 v1.5, which is `RS256` of JSON Web Signature. The
/// modulus and the exponent are big-endian bytes.
pub fn verify_sha256(
  message: BitArray,
  signature: BitArray,
  modulus modulus: BitArray,
  exponent exponent: BitArray,
) -> Bool {
  verify(atom.create("rsa"), atom.create("sha256"), message, signature, [
    exponent,
    modulus,
  ])
}

@external(erlang, "crypto", "verify")
fn verify(
  algorithm: Atom,
  digest: Atom,
  message: BitArray,
  signature: BitArray,
  key: List(BitArray),
) -> Bool

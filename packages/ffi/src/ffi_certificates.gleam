//// Certificates for two programs of ours that trust nobody else, through
//// `public_key` of Erlang. The authority lives as long as the call: its key is
//// never given out, so nobody can add a third one later.

import gleam/bit_array
import gleam/crypto
import gleam/dynamic.{type Dynamic}
import gleam/erlang/atom
import gleam/erlang/charlist

/// Texts in PEM. `authority` signed both pairs.
pub type Pairs {
  Pairs(authority: String, server: Pair, client: Pair)
}

pub type Pair {
  Pair(certificate: String, key: String)
}

/// New keys on the curve P-256. The server answers to this name.
pub fn pairs(server_name: String) -> Pairs {
  let own = generate(named_curve())
  let authority = named("kumonren-authority")
  let own_id = dynamic.bit_array(crypto.strong_random_bytes(20))
  let signed = fn(subject, key, extensions) {
    certificate(subject, authority, key, extensions) |> sign(own)
  }
  let signer =
    tuple([name("AuthorityKeyIdentifier"), own_id, no_value(), no_value()])
  let pair = fn(subject, extensions) {
    let key = generate(named_curve())
    let extensions = [
      extension(35, critical: False, value: signer),
      ..extensions
    ]
    Pair(
      pem("Certificate", signed(named(subject), key, extensions)),
      pem("PrivateKeyInfo", encode(atom.create("PrivateKeyInfo"), key)),
    )
  }
  let may_sign =
    tuple([name("BasicConstraints"), dynamic.bool(True), no_value()])
  let signs = dynamic.list([name("keyCertSign")])
  let address = charlist.from_string(server_name)
  let addresses = dynamic.list([tuple([name("dNSName"), to_dynamic(address)])])
  Pairs(
    authority: pem(
      "Certificate",
      signed(authority, own, [
        extension(14, critical: False, value: own_id),
        extension(15, critical: True, value: signs),
        extension(19, critical: True, value: may_sign),
      ]),
    ),
    server: pair("kumonren-server", [
      extension(17, critical: False, value: addresses),
    ]),
    client: pair("kumonren-client", []),
  )
}

/// `OTPTBSCertificate` of `public_key.hrl`. It does not end: the two pairs live
/// as long as the installation, and one that ran out would stop it.
fn certificate(
  subject: Dynamic,
  issuer: Dynamic,
  key: Dynamic,
  extensions: List(Dynamic),
) -> Dynamic {
  let serial = bit_array.append(<<1>>, crypto.strong_random_bytes(15))
  tuple([
    name("OTPTBSCertificate"),
    name("v3"),
    unsigned(serial),
    tuple([name("SignatureAlgorithm"), ecdsa_with_sha256(), no_value()]),
    issuer,
    tuple([
      name("Validity"),
      time("utcTime", "000101000000Z"),
      time("generalTime", "99991231235959Z"),
    ]),
    subject,
    tuple([
      name("OTPSubjectPublicKeyInfo"),
      tuple([name("PublicKeyAlgorithm"), ec_public_key(), named_curve()]),
      tuple([name("ECPoint"), element(5, key)]),
    ]),
    no_value(),
    no_value(),
    dynamic.list(extensions),
  ])
}

fn time(kind: String, value: String) -> Dynamic {
  tuple([name(kind), to_dynamic(charlist.from_string(value))])
}

/// A name with nothing but `commonName`.
fn named(text: String) -> Dynamic {
  let common =
    tuple([
      name("AttributeTypeAndValue"),
      numbers([2, 5, 4, 3]),
      tuple([name("utf8String"), dynamic.string(text)]),
    ])
  tuple([name("rdnSequence"), dynamic.list([dynamic.list([common])])])
}

/// By the last number of its identifier.
fn extension(
  number: Int,
  critical critical: Bool,
  value value: Dynamic,
) -> Dynamic {
  let id = numbers([2, 5, 29, number])
  tuple([name("Extension"), id, dynamic.bool(critical), value])
}

fn named_curve() -> Dynamic {
  tuple([name("namedCurve"), numbers([1, 2, 840, 10_045, 3, 1, 7])])
}

fn ec_public_key() -> Dynamic {
  numbers([1, 2, 840, 10_045, 2, 1])
}

fn ecdsa_with_sha256() -> Dynamic {
  numbers([1, 2, 840, 10_045, 4, 3, 2])
}

fn numbers(all: List(Int)) -> Dynamic {
  list_to_tuple(all)
}

fn tuple(all: List(Dynamic)) -> Dynamic {
  list_to_tuple(all)
}

fn no_value() -> Dynamic {
  name("asn1_NOVALUE")
}

fn name(text: String) -> Dynamic {
  atom.to_dynamic(atom.create(text))
}

fn pem(kind: String, bytes: BitArray) -> String {
  let entry =
    tuple([name(kind), dynamic.bit_array(bytes), name("not_encrypted")])
  pem_encode([entry])
}

@external(erlang, "erlang", "list_to_tuple")
fn list_to_tuple(all: List(a)) -> Dynamic

@external(erlang, "erlang", "element")
fn element(number: Int, of: Dynamic) -> Dynamic

@external(erlang, "binary", "decode_unsigned")
fn unsigned(bytes: BitArray) -> Dynamic

@external(erlang, "gleam_stdlib", "identity")
fn to_dynamic(value: a) -> Dynamic

@external(erlang, "public_key", "generate_key")
fn generate(curve: Dynamic) -> Dynamic

@external(erlang, "public_key", "pkix_sign")
fn sign(certificate: Dynamic, key: Dynamic) -> BitArray

@external(erlang, "public_key", "der_encode")
fn encode(kind: atom.Atom, key: Dynamic) -> BitArray

@external(erlang, "public_key", "pem_encode")
fn pem_encode(entries: List(Dynamic)) -> String

//// Authorities that are trusted beside the ones of the system. The check of the
//// certificate and of the name of a server is the one of every other request.

import exception
import ffi/download
import ffi/http_messages
import gleam/bit_array
import gleam/bool
import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode
import gleam/erlang/atom.{type Atom}
import gleam/list
import gleam/result
import gleam/string

/// Certificates in DER. Nothing in place of the authorities of the system, which
/// are large and stay where every process shares them.
pub opaque type Authorities {
  Authorities(added: List(BitArray))
}

pub type Failure {
  /// Not PEM with certificates alone, or one of them cannot be read.
  BundleUnreadable
  /// The authorities of the system are not where Erlang looks for them.
  SystemUnreadable
}

/// Only the authorities of the system.
pub const system = Authorities([])

/// What `ffi` offers beside `http_trusting`.
pub type Operations {
  Operations(
    system: Authorities,
    adds_none: fn(Authorities) -> Bool,
    from_pem: fn(BitArray) -> Result(Authorities, Failure),
    to_pem: fn(Authorities) -> Result(String, Failure),
  )
}

pub const operations = Operations(system:, adds_none:, from_pem:, to_pem:)

fn adds_none(authorities: Authorities) -> Bool {
  authorities.added == []
}

/// The certificates of a PEM text. One that cannot be read refuses the text, and
/// so does a private key: the bundle goes to others.
fn from_pem(pem: BitArray) -> Result(Authorities, Failure) {
  use entries <- result.try(
    exception.rescue(fn() { pem_decode(pem) })
    |> result.replace_error(BundleUnreadable),
  )
  use added <- result.try(
    list.try_map(entries, fn(entry) {
      let #(kind, der, _) = entry
      use <- bool.guard(
        kind != atom.create("Certificate"),
        Error(BundleUnreadable),
      )
      exception.rescue(fn() { certificate(der, atom.create("otp")) })
      |> result.replace(der)
      |> result.replace_error(BundleUnreadable)
    }),
  )
  // A block that Erlang does not know, or one without its end, is no entry.
  use text <- result.try(
    bit_array.to_string(pem) |> result.replace_error(BundleUnreadable),
  )
  let blocks = list.length(string.split(text, "-----BEGIN ")) - 1
  case added != [] && list.length(added) == blocks {
    True -> Ok(Authorities(added))
    False -> Error(BundleUnreadable)
  }
}

/// One request to a server whose certificate one of these, or one of the system,
/// has signed.
pub fn send(
  authorities: Authorities,
  method: String,
  request: request,
  timeout_ms: Int,
) -> Result(http_messages.Reply, http_messages.Failure) {
  use _ <- result.try(
    http_messages.start() |> result.replace_error(http_messages.Broken),
  )
  use tls <- result.try(tls(authorities))
  http_messages.httpc_request(
    atom.create(method),
    request,
    list.append(tls, http_messages.request_options(timeout_ms)),
    http_messages.client_options([]),
  )
  |> http_messages.reply
}

/// Without added ones `httpc` takes the same options itself.
fn tls(
  authorities: Authorities,
) -> Result(List(#(Atom, Dynamic)), http_messages.Failure) {
  use <- bool.guard(adds_none(authorities), Ok([]))
  use system <- result.map(
    download.authorities() |> result.replace_error(http_messages.TlsRefused),
  )
  let added = list.map(authorities.added, dynamic.bit_array)
  let verified = download.verified(list.append(added, system))
  [#(atom.create("ssl"), dynamic.list(verified))]
}

/// These and the ones of the system as one PEM text, for another program.
fn to_pem(authorities: Authorities) -> Result(String, Failure) {
  use system <- result.try(
    download.authorities() |> result.replace_error(SystemUnreadable),
  )
  // `{cert, Der, Decoded}`
  use system <- result.try(
    list.try_map(system, decode.run(_, decode.at([1], decode.bit_array)))
    |> result.replace_error(SystemUnreadable),
  )
  list.append(authorities.added, system)
  |> list.map(fn(der) {
    #(
      atom.create("Certificate"),
      der,
      atom.to_dynamic(atom.create("not_encrypted")),
    )
  })
  |> pem_encode
  |> bit_array.to_string
  |> result.replace_error(SystemUnreadable)
}

@external(erlang, "public_key", "pem_decode")
fn pem_decode(pem: BitArray) -> List(#(Atom, BitArray, Dynamic))

@external(erlang, "public_key", "pem_encode")
fn pem_encode(entries: List(#(Atom, BitArray, Dynamic))) -> BitArray

@external(erlang, "public_key", "pkix_decode_cert")
fn certificate(der: BitArray, kind: Atom) -> Dynamic

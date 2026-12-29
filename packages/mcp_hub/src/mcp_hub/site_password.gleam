//// The password that a person stores for a website: sealed like a
//// personal key, bound to the person and the origin of the site.

import mcp_hub/vault.{type Vault, Person, Sealed}

pub type Failure {
  NotSealed
  NotOpened
}

pub type Operations {
  Operations(
    /// Vault, person, origin and password.
    seal: fn(Vault, String, String, String) -> Result(BitArray, Failure),
    /// Vault, person, origin and what `seal` gave.
    open: fn(Vault, String, String, BitArray) -> Result(String, Failure),
    /// Whether the secret of now opens it.
    is_current: fn(Vault, String, String, BitArray) -> Bool,
  )
}

pub const operations = Operations(seal:, open:, is_current:)

/// No server of the catalog is asked for this header.
const server = "browser"

const header = "password"

fn seal(
  vault: Vault,
  person: String,
  origin: String,
  password: String,
) -> Result(BitArray, Failure) {
  case vault.seal(vault, server, Person(person), header, origin, password) {
    Ok(sealed) -> Ok(sealed.bytes)
    Error(vault.NotSealed) -> Error(NotSealed)
  }
}

fn open(
  vault: Vault,
  person: String,
  origin: String,
  bytes: BitArray,
) -> Result(String, Failure) {
  case vault.open(vault, record(person, origin, bytes)) {
    Ok(password) -> Ok(password)
    Error(vault.NotOpened) | Error(vault.NotText) -> Error(NotOpened)
  }
}

fn is_current(
  vault: Vault,
  person: String,
  origin: String,
  bytes: BitArray,
) -> Bool {
  vault.is_current(vault, record(person, origin, bytes))
}

fn record(person: String, origin: String, bytes: BitArray) -> vault.Sealed {
  Sealed(server:, owner: Person(person), header:, url: origin, bytes:)
}

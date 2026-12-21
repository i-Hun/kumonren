//// Slice: make the sandbox of one agent run.

import gleam/bit_array
import gleam/crypto
import gleam/result
import gleam/string
import sandbox/domain.{Specification}
import sandbox/ports.{type Driver, type DriverError}

pub type Command {
  Command(name: String, keeps_work: Bool)
}

pub type Started {
  Started(address: String, token: String)
}

pub type Refusal {
  InvalidName
  Driver(DriverError)
}

/// `secret` belongs to the launcher. The token of a sandbox follows from it, so
/// a repeated start gives the same answer and nothing has to be stored.
pub fn handle(
  driver: Driver,
  secret: String,
  command: Command,
) -> Result(Started, Refusal) {
  use name <- result.try(
    domain.name(command.name) |> result.replace_error(InvalidName),
  )
  let token = token(secret, command.name)
  let specification =
    Specification(name:, keeps_work: command.keeps_work, token:)
  driver.ensure(specification)
  |> result.map(Started(_, token))
  |> result.map_error(Driver)
}

fn token(secret: String, name: String) -> String {
  crypto.hmac(
    bit_array.from_string("sandbox:" <> name),
    crypto.Sha256,
    bit_array.from_string(secret),
  )
  |> bit_array.base16_encode
  |> string.lowercase
}

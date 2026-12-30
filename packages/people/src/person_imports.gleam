//// The second public file of the people module: the people of another
//// platform. An imported person is known here and not let in. When they sign in,
//// the door of the installation decides as for anybody new, so an import widens
//// no right; whoever that platform shut out is shut out here.

import gleam/bit_array
import gleam/crypto
import gleam/result
import gleam/string
import people
import people/import_person/handler
import people/import_person/postgres
import people/ports
import pog

/// The person that the database has now. `new` when this call added them.
pub type Imported {
  Imported(id: String, new: Bool, shut_out: Bool)
}

/// Why nobody was added.
pub type Refusal {
  NotIdentified
  LocalIssuer
  Refused(people.Refusal)
}

/// Adds the person whom the provider `issuer` calls `subject`, once. Somebody
/// who is here already stays as they are, also when `shut_out` is set.
pub fn person(
  database: pog.Connection,
  issuer issuer: String,
  subject subject: String,
  name name: String,
  shut_out shut_out: Bool,
) -> Result(Imported, Refusal) {
  let id =
    crypto.strong_random_bytes(16)
    |> bit_array.base16_encode
    |> string.lowercase
  let command = handler.Command(id:, issuer:, subject:, name:, shut_out:)
  use command <- result.try(case handler.prepare(command) {
    Ok(command) -> Ok(command)
    Error(handler.NotIdentified) -> Error(NotIdentified)
    Error(handler.LocalIssuer) -> Error(LocalIssuer)
  })
  postgres.write(database, command)
  |> result.map(fn(written) {
    Imported(id: written.id, new: written.new, shut_out: written.shut_out)
  })
  |> result.map_error(fn(error) { Refused(failed(error)) })
}

fn failed(error: ports.StoreError) -> people.Refusal {
  case error {
    ports.StoreUnavailable -> people.TryAgain(detail: "database")
    ports.StoreDefect(detail:) -> people.Failed(detail:)
  }
}

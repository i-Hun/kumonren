//// Slice: keeps the shared key of a server for the address that it has now. A
//// server with personal keys has one only for the secret of our client, and that
//// is for the token endpoint of its provider.

import gleam/bool
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import mcp_hub/catalog
import mcp_hub/offered
import mcp_hub/ports
import mcp_hub/vault

/// `value` is the key itself: do not log this record.
pub type Command {
  Command(
    scope: String,
    server: String,
    header: String,
    value: String,
    person: String,
  )
}

/// None of them holds the value.
pub type Refusal {
  InvalidHeader
  InvalidValue
  /// It is not in this scope, is switched off or has no published text.
  NoSuchServer
  /// Its text says that each person has a key of their own.
  PersonalKeys
  NotSealed
  Store(ports.StoreError)
}

/// Gives the address that the key is for.
pub fn handle(
  servers: ports.Catalog,
  keys: ports.Keys,
  command: Command,
) -> Result(String, Refusal) {
  let header = string.lowercase(command.header)
  use <- bool.guard(!vault.valid_header(header), Error(InvalidHeader))
  use <- bool.guard(!vault.valid_value(command.value), Error(InvalidValue))
  use entries <- result.try(servers.entries() |> result.map_error(Store))
  use entry <- result.try(
    list.find(entries, fn(entry) {
      entry == catalog.Entry(name: command.server, scope: command.scope)
    })
    |> result.replace_error(NoSuchServer),
  )
  use text <- result.try(
    offered.server(servers, entry) |> result.map_error(Store),
  )
  use server <- result.try(case text {
    Some(offered.Readable(server)) -> Ok(server)
    Some(offered.Unreadable(_)) | None -> Error(NoSuchServer)
  })
  use url <- result.try(case server.key {
    catalog.Shared -> Ok(server.url)
    catalog.Personal(sign_in) if header == vault.client_secret_header ->
      Ok(sign_in.token_endpoint)
    catalog.Personal(_) -> Error(PersonalKeys)
  })
  use sealed <- result.try(
    vault.seal(
      keys.vault,
      command.server,
      vault.Everybody,
      header,
      url,
      command.value,
    )
    |> result.replace_error(NotSealed),
  )
  keys.keep(sealed, None, entry, command.person)
  |> result.replace(sealed.url)
  |> result.map_error(Store)
}

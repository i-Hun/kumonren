//// What lets somebody in from outside and comes back with a backup. Nobody knows
//// what of it was taken away since, so none of it works until somebody gives it
//// again. The settings of the environment are of now, and stay.

import api_keys
import browser
import directory_settings
import gleam/int
import gleam/list
import gleam/result
import gleam/string
import mcp_hub
import pog
import session_machines
import sign_in_providers
import storage
import webhooks

pub type Failure {
  KeysNotRevoked(api_keys.Trouble)
  MachinesNotRevoked(storage.Failure)
  /// Those where programs hear of their turns.
  AddressesStillOn(storage.Failure)
  DirectoryKeysNotDeleted(storage.Failure)
  ProvidersNotSwitchedOff(storage.Failure)
  /// `mcp_hub` has no public type for what its store says here.
  ServersNotSwitchedOff(detail: String)
  /// Those of people for MCP servers.
  PersonKeysNotDeleted(storage.Failure)
  /// Those of people for websites.
  SignInsNotDeleted(storage.Failure)
}

/// A line for the operator about each kind. Every step may be run again.
pub fn end(database: pog.Connection) -> Result(List(String), Failure) {
  use program_keys <- result.try(
    api_keys.revoke_every(database) |> result.map_error(KeysNotRevoked),
  )
  use machines <- result.try(
    session_machines.revoke_every(database)
    |> result.map_error(MachinesNotRevoked),
  )
  use addresses <- result.try(
    webhooks.turn_off_every(database) |> result.map_error(AddressesStillOn),
  )
  use directory_keys <- result.try(
    directory_settings.remove_every_key(database)
    |> result.map_error(DirectoryKeysNotDeleted),
  )
  use providers <- result.try(
    sign_in_providers.switch_all_off(database)
    |> result.map_error(ProvidersNotSwitchedOff),
  )
  use servers <- result.try(
    mcp_hub.switch_all_off(database)
    |> result.map_error(fn(error) {
      ServersNotSwitchedOff(string.inspect(error))
    }),
  )
  use keys <- result.try(
    mcp_hub.forget_all_person_keys(database)
    |> result.map_error(PersonKeysNotDeleted),
  )
  use sign_ins <- result.map(
    browser.forget_all(database) |> result.map_error(SignInsNotDeleted),
  )
  [
    "api keys: " <> int.to_string(program_keys) <> " revoked",
    "machine credentials: " <> int.to_string(machines) <> " revoked",
    "notifications: " <> int.to_string(addresses) <> " addresses switched off",
    "directory keys: " <> int.to_string(directory_keys) <> " deleted",
    "sign-in providers: " <> switched_off(providers),
    "mcp servers: "
      <> int.to_string(servers)
      <> " switched off, "
      <> int.to_string(keys)
      <> " keys of people deleted",
    "website sign-ins: " <> int.to_string(sign_ins) <> " deleted",
  ]
}

/// The provider of the environment stays on, and the emergency account needs
/// none of them, so nobody is locked out for good.
fn switched_off(providers: List(String)) -> String {
  let count = int.to_string(list.length(providers)) <> " switched off"
  case providers {
    [] -> count
    _ ->
      count
      <> ": "
      <> string.join(list.sort(providers, string.compare), ", ")
      <> ". Without another administrator, turn them on with `emergency on`"
  }
}

/// For the terminal.
pub fn failure_to_string(failure: Failure) -> String {
  case failure {
    KeysNotRevoked(trouble) -> string.inspect(trouble)
    ServersNotSwitchedOff(detail:) -> detail
    AddressesStillOn(failure)
    | DirectoryKeysNotDeleted(failure)
    | MachinesNotRevoked(failure)
    | PersonKeysNotDeleted(failure)
    | ProvidersNotSwitchedOff(failure)
    | SignInsNotDeleted(failure) -> string.inspect(failure)
  }
}

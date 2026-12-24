//// Slice: after the secret of the vault has changed, seals every stored key with
//// the new one and says what is left. Each key is replaced on its own, so a run
//// that was interrupted is simply repeated.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import mcp_hub/catalog.{type Entry}
import mcp_hub/ports
import mcp_hub/vault.{type Sealed, type Vault}

/// A key with the server that it belongs to.
pub type Stored {
  Stored(sealed: Sealed, entry: Entry)
}

pub type Store {
  Store(
    all: fn() -> Result(List(Stored), ports.StoreError),
    /// Puts the second in the place of the first. `False`: the first is gone, or
    /// a call is asking the provider for the next key of this person.
    replace: fn(Stored, Sealed) -> Result(Bool, ports.StoreError),
  )
}

/// A key that the previous secret is still needed for, or that nothing opens.
pub type Left {
  /// Without a person it is the shared key. `busy`: it changed or was in use
  /// during the run, and another run takes it. Otherwise neither secret opens it.
  Left(server: String, owner: Option(String), busy: Bool)
}

pub type Report {
  Report(resealed: Int, left: List(Left))
}

pub type Refusal {
  NotSealed
  Failed(ports.StoreError)
}

pub fn handle(store: Store, vault: Vault) -> Result(Report, Refusal) {
  use found <- result.try(old(store, vault))
  use resealed <- result.try(
    list.try_fold(found, 0, fn(count, stored) {
      use done <- result.map(reseal(store, vault, stored))
      case done {
        True -> count + 1
        False -> count
      }
    }),
  )
  // Read again: only what is stored now says what still needs the old secret.
  use rest <- result.map(old(store, vault))
  let left =
    list.map(rest, fn(stored) {
      let owner = case stored.sealed.owner {
        vault.Everybody -> None
        vault.Person(id:) -> Some(id)
      }
      let busy = result.is_ok(vault.open(vault, stored.sealed))
      Left(stored.sealed.server, owner, busy)
    })
  Report(resealed:, left:)
}

fn old(store: Store, vault: Vault) -> Result(List(Stored), Refusal) {
  use all <- result.map(store.all() |> result.map_error(Failed))
  list.filter(all, fn(stored) { !vault.is_current(vault, stored.sealed) })
}

fn reseal(store: Store, vault: Vault, stored: Stored) -> Result(Bool, Refusal) {
  let vault.Sealed(server:, owner:, header:, url:, ..) = stored.sealed
  case vault.open(vault, stored.sealed) {
    Error(Nil) -> Ok(False)
    Ok(value) -> {
      use next <- result.try(
        vault.seal(vault, server, owner, header, url, value)
        |> result.replace_error(NotSealed),
      )
      store.replace(stored, next) |> result.map_error(Failed)
    }
  }
}

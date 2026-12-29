//// The PostgreSQL adapters of all slices and the registry, as one store.

import gleam/list
import gleam/result
import pog
import registry
import skill_hub/change_access/postgres as change_access
import skill_hub/change_state/postgres as change_state
import skill_hub/decide_proposal/postgres as decide_proposal
import skill_hub/domain
import skill_hub/import_package/postgres as import_package
import skill_hub/list_access/postgres as list_access
import skill_hub/list_proposals/postgres as list_proposals
import skill_hub/ports
import skill_hub/postgres as shared
import skill_hub/propose/postgres as propose
import skill_hub/restore_access/postgres as restore_access
import skill_hub/skill_state/postgres as state
import skill_hub/versions
import storage

/// The store of all slices. Versions and labels go to the registry, the rest to
/// tables of this module.
pub fn postgres(database: pog.Connection) -> ports.Store(registry.Refusal) {
  build(database, registry.postgres(database))
}

/// Inside the open transaction of the caller. Imports and decisions of
/// proposals open their own and are not for this store.
pub fn in_transaction(
  transaction: pog.Connection,
) -> ports.Store(registry.Refusal) {
  build(transaction, registry.in_transaction(transaction))
}

fn build(
  database: pog.Connection,
  store: registry.Store,
) -> ports.Store(registry.Refusal) {
  ports.Store(
    offered: domain.Offered([], []),
    import_package: import_package.add(database, _),
    list_imports: import_package.list_of(database, _),
    origin: fn(key, number) { import_package.origin(database, key, number) },
    save_draft: fn(key, draft) { versions.save_draft(store, key, draft) },
    change_state: fn(key, change) { versions.change_state(store, key, change) },
    read_version: fn(key, number) {
      versions.read(store, key, registry.Numbered(number))
    },
    read_label: fn(key, label) {
      use archived <- result.try(archived_in(database, [key.scope]))
      case list.contains(archived, #(key.scope, key.name)) {
        True -> Error(registry.NotFound)
        False -> versions.read(store, key, registry.Labelled(label))
      }
    },
    keep_card: fn(sha256, card) {
      change_state.keep_card(database, sha256, card)
    },
    find_cards: fn(digests) { shared.find_cards(database, digests) },
    owned: fn(key) { versions.owned(store, key) },
    last_access: fn(key, with) { change_access.last(database, key, with) },
    add_access: fn(key, access) { change_access.add(database, key, access) },
    list_access: fn(key) { list_access.list(database, key) },
    current_shares: fn() { restore_access.current(database) },
    limit_shares: fn(keep, by) { restore_access.limit(database, keep:, by:) },
    list_shared: fn(scopes) { shared.list_shared(database, scopes) },
    shown: fn(key, number) { versions.shown(store, key, number) },
    add_proposal: propose.add(database, _),
    list_proposals: fn(scopes, using) {
      list_proposals.list(database, scopes, using)
    },
    find_proposal: fn(scopes, using, id) {
      shared.find_proposal(database, scopes, using, id)
    },
    decide_proposal: decide_proposal.decide(database, _),
    list_label: fn(scopes, singles, label) {
      versions.list_label(store, scopes, singles, label)
    },
  )
}

fn archived_in(
  database: pog.Connection,
  scopes: List(String),
) -> Result(List(#(String, String)), registry.Refusal) {
  state.archived(database, scopes)
  |> result.map(list.map(_, fn(one) { #(one.scope, one.name) }))
  |> result.map_error(fn(failure) {
    case failure {
      storage.Unavailable -> registry.TryAgain
      storage.Constraint(detail) | storage.Defect(detail) ->
        registry.Failed(detail)
    }
  })
}

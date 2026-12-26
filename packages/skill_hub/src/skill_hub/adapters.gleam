//// The PostgreSQL adapters of all slices and the registry, as one store.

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
import skill_hub/versions

/// The store of all slices. Versions and labels go to the registry, the rest to
/// tables of this module.
pub fn postgres(db: pog.Connection) -> ports.Store(registry.Refusal) {
  let store = registry.postgres(db)
  ports.Store(
    offered: domain.Offered([], []),
    import_package: import_package.add(db, _),
    list_imports: import_package.list_of(db, _),
    origin: fn(key, number) { import_package.origin(db, key, number) },
    save_draft: fn(key, draft) { versions.save_draft(store, key, draft) },
    change_state: fn(key, change) { versions.change_state(store, key, change) },
    read_version: fn(key, number) {
      versions.read(store, key, registry.Numbered(number))
    },
    read_label: fn(key, label) {
      versions.read(store, key, registry.Labelled(label))
    },
    keep_card: fn(sha256, card) { change_state.keep_card(db, sha256, card) },
    find_cards: fn(digests) { shared.find_cards(db, digests) },
    owned: fn(key) { versions.owned(store, key) },
    last_access: fn(key, with) { change_access.last(db, key, with) },
    add_access: fn(key, access) { change_access.add(db, key, access) },
    list_access: fn(key) { list_access.list(db, key) },
    current_shares: fn() { restore_access.current(db) },
    limit_shares: fn(keep, by) { restore_access.limit(db, keep:, by:) },
    list_shared: fn(scopes) { shared.list_shared(db, scopes) },
    shown: fn(key, number) { versions.shown(store, key, number) },
    add_proposal: propose.add(db, _),
    list_proposals: fn(scopes, using) { list_proposals.list(db, scopes, using) },
    find_proposal: fn(scopes, using, id) {
      shared.find_proposal(db, scopes, using, id)
    },
    decide_proposal: decide_proposal.decide(db, _),
    list_label: fn(scopes, singles, label) {
      versions.list_label(store, scopes, singles, label)
    },
  )
}

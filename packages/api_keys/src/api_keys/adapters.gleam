//// The PostgreSQL adapters of all slices, as one store.

import api_keys/check_key/postgres as check_key
import api_keys/count_request/postgres as count_request
import api_keys/create_key/postgres as create_key
import api_keys/database
import api_keys/list_keys/postgres as list_keys
import api_keys/ports
import api_keys/revoke_key/postgres as revoke_key

pub fn store(scope: database.Scope) -> ports.Store {
  let db = database.connection(scope)
  ports.Store(
    insert: create_key.insert(scope, _),
    find_by_digest: check_key.find_by_digest(db, _),
    find: check_key.find(db, _),
    list: list_keys.list(db, _),
    revoke: fn(id, by) { revoke_key.revoke(scope, id, by) },
    revoke_all: fn(owner, by) { revoke_key.revoke_all(scope, owner, by) },
    count: count_request.count(db, _),
  )
}

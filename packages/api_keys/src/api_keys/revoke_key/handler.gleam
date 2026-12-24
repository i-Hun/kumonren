//// Slice: ends keys, at once and for good. The caller checks who may.

import api_keys/domain
import api_keys/ports
import gleam/option.{type Option, None, Some}
import gleam/result

/// A repeat of a revocation succeeds and changes nothing.
pub fn one(
  store: ports.Store,
  id: String,
  by: String,
) -> Result(domain.Key, ports.StoreError) {
  use found <- result.try(store.find(id))
  case found {
    None -> Error(ports.Refused(domain.NotFound))
    Some(key) -> {
      use Nil <- result.map(store.revoke(id, by))
      domain.Key(..key, live: False)
    }
  }
}

/// Every key of one owner, or of everybody. How many it ended.
pub fn all(
  store: ports.Store,
  owner: Option(domain.Owner),
  by: String,
) -> Result(Int, ports.StoreError) {
  store.revoke_all(owner, by)
}

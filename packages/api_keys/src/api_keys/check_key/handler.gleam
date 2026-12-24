//// Slice: the key behind a secret or an id, only while it works.

import api_keys/domain
import api_keys/ports
import gleam/option.{None, Some}
import gleam/result

pub fn by_digest(
  store: ports.Store,
  digest: BitArray,
) -> Result(domain.Key, ports.StoreError) {
  store.find_by_digest(digest) |> result.try(live)
}

pub fn by_id(
  store: ports.Store,
  id: String,
) -> Result(domain.Key, ports.StoreError) {
  store.find(id) |> result.try(live)
}

fn live(
  found: option.Option(domain.Key),
) -> Result(domain.Key, ports.StoreError) {
  case found {
    Some(key) if key.live -> Ok(key)
    Some(_) | None -> Error(ports.Refused(domain.NotFound))
  }
}

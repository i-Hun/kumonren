//// Slice: the keys of an owner or of everybody, dead ones too, without
//// secrets. The caller checks who may see them.

import api_keys/domain
import api_keys/ports
import gleam/option.{type Option}

pub fn handle(
  store: ports.Store,
  owner: Option(domain.Owner),
) -> Result(List(domain.Key), ports.StoreError) {
  store.list(owner)
}

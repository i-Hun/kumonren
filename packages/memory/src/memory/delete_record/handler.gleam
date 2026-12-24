//// Slice: remove a record for good.

import memory/ports

pub fn handle(
  store: ports.Store,
  named: ports.Named,
) -> Result(Nil, ports.StoreError) {
  store.delete(named)
}

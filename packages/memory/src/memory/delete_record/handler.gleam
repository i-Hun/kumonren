//// Slice: remove a record for good.

import memory/ports

/// A record that is gone already is `NotFound`, also for a repeat.
pub fn handle(
  store: ports.Store,
  named: ports.Named,
) -> Result(Nil, ports.StoreError) {
  store.delete(named)
}

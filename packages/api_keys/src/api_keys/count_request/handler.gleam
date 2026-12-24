//// Slice: may an owner send one more request now. All keys of an owner share
//// one count, in fixed minutes.

import api_keys/domain
import api_keys/ports
import gleam/result

pub fn handle(
  store: ports.Store,
  owner: domain.Owner,
  per_minute: Int,
) -> Result(Nil, ports.StoreError) {
  use #(used, seconds_left) <- result.try(store.count(owner))
  case used <= per_minute {
    True -> Ok(Nil)
    False -> Error(ports.Refused(domain.TooMany(retry_after: seconds_left)))
  }
}

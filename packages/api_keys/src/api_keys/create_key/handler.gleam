//// Slice: a new key. The secret is made by the caller and only its digest is
//// kept, so nobody can show it again.

import api_keys/domain
import api_keys/ports
import gleam/result

pub fn handle(
  store: ports.Store,
  new: ports.New,
) -> Result(domain.Key, ports.StoreError) {
  use _ <- result.try(
    domain.check_new(new.name, new.days) |> result.map_error(ports.Refused),
  )
  store.insert(new)
}

//// Slice: the person ends the session of this browser. It works without the
//// provider and for a session that is over already.

import people/ports
import people/secret.{type Secret}

pub fn handle(
  store: ports.Store,
  secret: Secret,
) -> Result(Nil, ports.StoreError) {
  store.end_session(secret.digest(secret))
}

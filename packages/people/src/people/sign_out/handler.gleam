//// Slice: the person ends the session of this browser. It works without the
//// provider and for a session that is over already.

import people/ports
import people/secret.{type Secret}

/// Any secret is fine: without a session nothing happens.
pub fn handle(
  store: ports.Store,
  secret: Secret,
) -> Result(Nil, ports.StoreError) {
  store.sign_out(secret.digest(secret))
}

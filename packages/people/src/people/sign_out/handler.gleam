//// Slice: the person ends the session of this browser. It works without the
//// provider and for a session that is over already.

import people/database
import people/ports
import people/secret.{type Secret}
import people/session_store

/// Any secret is fine: without a session nothing happens.
pub fn handle(
  store: database.Scope,
  secret: Secret,
) -> Result(Nil, ports.StoreError) {
  session_store.sign_out(store, secret.digest(secret))
}
